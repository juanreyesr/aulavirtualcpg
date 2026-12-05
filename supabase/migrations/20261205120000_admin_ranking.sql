-- Ranking de participación para administradores.
--
-- Devuelve, para el período indicado, a las personas que están en el top N de alguno
-- de los tres rankings:
--   * r_live : sesiones en vivo distintas a las que asistió (misma sesión y día = 1)
--   * r_cert : certificados emitidos (uno por video)
--   * r_total: sesiones + certificados (1 punto cada uno)
-- con nombre, correo y teléfono (el teléfono más reciente registrado en asistencia).
-- Se excluyen los números de prueba e invitado (0000, 100000) y, si se pide, los
-- colegiados cuyo perfil pertenece a un administrador.
-- Solo responde a administradores activos (contiene datos de contacto).

create or replace function aulacaeduc.admin_ranking(
  p_desde date default null,
  p_hasta date default null,
  p_limite integer default 50,
  p_excluir_admins boolean default false
)
returns table (
  collegiate_number text,
  nombre text,
  correo text,
  telefono text,
  sesiones integer,
  certificados integer,
  total integer,
  r_live integer,
  r_cert integer,
  r_total integer
)
language plpgsql
stable
security definer
set search_path = aulacaeduc, public
as $$
declare
  v_limite integer := least(greatest(coalesce(p_limite, 50), 1), 500);
begin
  if not aulacaeduc.is_active_admin() then
    raise exception 'No tienes permisos de administrador';
  end if;

  return query
  with excluidos as (
    select unnest(array['', '0000', '100000']) as n
    union
    select trim(p.collegiate_number)
    from aulacaeduc.cpg_user_profiles p
    join aulacaeduc.cpg_admin_users a on lower(a.email) = lower(p.email) and a.active
    where p_excluir_admins
  ),
  asis as (
    select trim(a.collegiate_number) as n, a.*
    from aulacaeduc.cpg_live_attendance a
    where (p_desde is null or (a.joined_at at time zone 'America/Guatemala')::date >= p_desde)
      and (p_hasta is null or (a.joined_at at time zone 'America/Guatemala')::date <= p_hasta)
  ),
  live as (
    select x.n, count(distinct (lower(trim(x.session_title)), (x.joined_at at time zone 'America/Guatemala')::date))::int as s
    from asis x
    where x.n not in (select e.n from excluidos e)
    group by x.n
  ),
  certs as (
    select trim(c.collegiate_number) as n, count(distinct c.video_id)::int as c
    from aulacaeduc.cpg_certificates c
    where (p_desde is null or (c.issued_at at time zone 'America/Guatemala')::date >= p_desde)
      and (p_hasta is null or (c.issued_at at time zone 'America/Guatemala')::date <= p_hasta)
      and trim(coalesce(c.collegiate_number, '')) not in (select e.n from excluidos e)
    group by 1
  ),
  base as (
    select coalesce(l.n, c.n) as n, coalesce(l.s, 0) as s, coalesce(c.c, 0) as c
    from live l full join certs c on c.n = l.n
  ),
  ranked as (
    select b.n, b.s, b.c, b.s + b.c as t,
      case when b.s > 0 then (row_number() over (order by b.s desc, b.c desc, b.n))::int end as rl,
      case when b.c > 0 then (row_number() over (order by b.c desc, b.s desc, b.n))::int end as rc,
      (row_number() over (order by b.s + b.c desc, b.s desc, b.c desc, b.n))::int as rt
    from base b
  ),
  top as (
    select * from ranked r where r.rl <= v_limite or r.rc <= v_limite or r.rt <= v_limite
  )
  select t.n,
    coalesce(
      (select p.name from aulacaeduc.cpg_user_profiles p where trim(p.collegiate_number) = t.n and coalesce(p.name, '') <> '' order by p.created_at desc limit 1),
      (select a.name from aulacaeduc.cpg_live_attendance a where trim(a.collegiate_number) = t.n and coalesce(a.name, '') <> '' order by a.joined_at desc limit 1),
      (select c.recipient_name from aulacaeduc.cpg_certificates c where trim(c.collegiate_number) = t.n order by c.issued_at desc limit 1)
    ),
    coalesce(
      (select p.email from aulacaeduc.cpg_user_profiles p where trim(p.collegiate_number) = t.n and coalesce(p.email, '') <> '' order by p.created_at desc limit 1),
      (select a.email from aulacaeduc.cpg_live_attendance a where trim(a.collegiate_number) = t.n and coalesce(a.email, '') <> '' order by a.joined_at desc limit 1)
    ),
    (select a.phone from aulacaeduc.cpg_live_attendance a where trim(a.collegiate_number) = t.n and coalesce(a.phone, '') <> '' order by a.joined_at desc limit 1),
    t.s, t.c, t.t, t.rl, t.rc, t.rt
  from top t
  order by t.rt;
end;
$$;

revoke all on function aulacaeduc.admin_ranking(date, date, integer, boolean) from public, anon;
grant execute on function aulacaeduc.admin_ranking(date, date, integer, boolean) to authenticated;
