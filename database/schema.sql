-- Voti del pranzo. Da incollare una volta sola nel SQL Editor di Supabase.
-- Il browser può chiamare solo natale_stato() e natale_vota(): la tabella non è leggibile,
-- quindi prima delle 17 i punteggi non escono dal database.

create schema if not exists natale;

create table if not exists natale.voti (
  giorno    smallint not null check (giorno in (25, 26)),
  dispositivo uuid   not null, -- codice casuale salvato nel browser: un voto per telefono al giorno
  menu      smallint not null check (menu between 1 and 10),
  servizio  smallint not null check (servizio between 1 and 10),
  location  smallint not null check (location between 1 and 10),
  abbiocco  smallint not null check (abbiocco between 1 and 10),
  creato_il timestamptz not null default now(),
  primary key (giorno, dispositivo)
);

alter table natale.voti enable row level security;

-- Giornata in corso: si cambia alle 5 del mattino, ora italiana.
create or replace function natale.giorno_a(adesso timestamptz)
returns smallint language sql immutable set search_path = '' as $$
  select case
    when adesso >= '2026-12-25 00:00+01' and adesso < '2026-12-26 05:00+01' then 25
    when adesso >= '2026-12-26 05:00+01' and adesso < '2026-12-27 05:00+01' then 26
  end::smallint
$$;

create or replace function natale.stato_a(adesso timestamptz, p_dispositivo uuid)
returns json language sql stable set search_path = '' as $$
  select json_build_object(
    'giorno', natale.giorno_a(adesso),
    'votanti', (
      select count(*) from natale.voti v where v.giorno = natale.giorno_a(adesso)
    ),
    'votato', exists (
      select 1 from natale.voti v
      where v.giorno = natale.giorno_a(adesso) and v.dispositivo = p_dispositivo
    ),
    'risultati', (
      select coalesce(json_object_agg(r.giorno, r.dati), '{}'::json)
      from (
        select v.giorno, json_build_object(
          'voti', count(*),
          'menu', round(avg(v.menu), 1),
          'servizio', round(avg(v.servizio), 1),
          'location', round(avg(v.location), 1),
          'abbiocco', round(avg(v.abbiocco), 1),
          'totale', round(avg(v.menu + v.servizio + v.location + v.abbiocco), 1)
        ) as dati
        from natale.voti v
        where v.giorno = natale.giorno_a(adesso)
          and adesso >= case v.giorno
            when 25 then '2026-12-25 17:00+01'::timestamptz
            else '2026-12-26 17:00+01'::timestamptz
          end
        group by v.giorno
      ) r
    )
  )
$$;

create or replace function natale.vota_a(
  adesso timestamptz, p_giorno int, p_dispositivo uuid,
  p_menu int, p_servizio int, p_location int, p_abbiocco int
) returns text language plpgsql set search_path = '' as $$
begin
  -- p_giorno è la giornata mostrata sul telefono: se nel frattempo è cambiata, non si vota quella sbagliata.
  if natale.giorno_a(adesso) is distinct from p_giorno::smallint or p_giorno is null then
    return 'chiuso';
  end if;
  insert into natale.voti (giorno, dispositivo, menu, servizio, location, abbiocco)
  values (p_giorno, p_dispositivo, p_menu, p_servizio, p_location, p_abbiocco)
  on conflict (giorno, dispositivo) do nothing;
  if not found then
    return 'gia_votato';
  end if;
  return 'ok';
end
$$;

-- Uniche due porte aperte al browser.
create or replace function public.natale_stato(p_dispositivo uuid)
returns json language sql stable security definer set search_path = '' as $$
  select natale.stato_a(now(), p_dispositivo)
$$;

create or replace function public.natale_vota(
  p_giorno int, p_dispositivo uuid, p_menu int, p_servizio int, p_location int, p_abbiocco int
) returns text language sql volatile security definer set search_path = '' as $$
  select natale.vota_a(now(), p_giorno, p_dispositivo, p_menu, p_servizio, p_location, p_abbiocco)
$$;

revoke all on schema natale from public, anon, authenticated;
revoke all on all tables in schema natale from public, anon, authenticated;
revoke all on all functions in schema natale from public, anon, authenticated;
revoke all on function public.natale_stato(uuid) from public;
revoke all on function public.natale_vota(int, uuid, int, int, int, int) from public;
grant execute on function public.natale_stato(uuid) to anon, authenticated;
grant execute on function public.natale_vota(int, uuid, int, int, int, int) to anon, authenticated;
