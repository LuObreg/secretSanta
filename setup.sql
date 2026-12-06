-- Santa Secreto database. Paste this whole file in Supabase > SQL Editor and run it.
-- Each person chooses their own password the first time they enter the site.
-- Enter as Santa before sharing the site: that account sees and edits everything.
-- Running it again is safe: it keeps the people, the passwords, the draw and the wishlists.
--
-- If someone forgets their password, Santa can reset it on the site. If Santa forgets it, run this:
--   update privado.personas set clave = null, fallos = 0, bloqueado_hasta = null where nombre = 'Santa';
--
-- Each new year: run this to clear the wishlists, then update the people and draw from Santa account:
--   delete from privado.deseos;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- The public API cannot reach this schema: only the functions at the bottom can.
create schema if not exists privado;
revoke all on schema privado from public;

create table if not exists privado.personas (
  nombre text primary key check (nombre = trim(nombre) and length(nombre) between 1 and 30),
  hogar text not null, -- people in the same household never draw each other
  clave text, -- hashed; null until the person chooses one
  regala_a text references privado.personas on delete set null,
  es_santa boolean not null default false, -- manages the draw and does not take part in it
  fallos int not null default 0,
  bloqueado_hasta timestamptz
);

create unique index if not exists personas_sin_repetir on privado.personas (lower(nombre));

create table if not exists privado.deseos (
  id bigint generated always as identity primary key,
  persona text not null references privado.personas on delete cascade,
  titulo text not null check (length(trim(titulo)) between 1 and 120),
  descripcion text not null default '' check (length(descripcion) <= 500),
  link text not null default '' check (link = '' or (link ~* '^https?://' and length(link) <= 2000))
);

create table if not exists privado.ajustes (
  id boolean primary key default true check (id), -- allows a single row
  monto int not null check (monto > 0)
);
insert into privado.ajustes (monto) values (35000) on conflict do nothing;

-- Only the first time: afterwards Santa adds and removes people.
insert into privado.personas (nombre, hogar)
select * from (values
  ('Sonia', 'a'), ('Oscar', 'a'), ('Tomas', 'a'),
  ('Noemi', 'b'),
  ('Andres', 'c'), ('Lucas', 'c'),
  ('Ines', 'd'), ('Luis', 'd'),
  ('Miriam', 'e'), ('Cecilia', 'e')
) inicial where not exists (select from privado.personas);
insert into privado.personas (nombre, hogar, es_santa) values ('Santa', '', true) on conflict do nothing;

-- Shuffles everyone until nobody has themselves or someone from their household.
create or replace function privado.sortear() returns void
language plpgsql set search_path = '' as $$
begin
  for intento in 1..1000 loop
    update privado.personas p set regala_a = b.nombre
    from (select nombre, row_number() over (order by nombre) n from privado.personas where not es_santa) a
    join (select nombre, row_number() over (order by random()) n from privado.personas where not es_santa) b using (n)
    where p.nombre = a.nombre;

    if not exists (
      select from privado.personas p join privado.personas r on r.nombre = p.regala_a
      where p.hogar = r.hogar
    ) then return; end if;
  end loop;
  raise exception 'No salió un sorteo válido. Revisá los hogares: ninguno puede tener más de la mitad de las personas.';
end $$;

-- 10 wrong passwords in a row lock that person for 15 minutes. Uppercase does not matter.
create or replace function privado.validar(p_nombre text, p_clave text) returns boolean
language plpgsql set search_path = '' as $$
declare p privado.personas;
begin
  select * into p from privado.personas where nombre = p_nombre for update;
  if not found or p.clave is null or p.bloqueado_hasta > now() then return false; end if;

  if p.clave = extensions.crypt(lower(trim(p_clave)), p.clave) then
    update privado.personas set fallos = 0, bloqueado_hasta = null where nombre = p_nombre;
    return true;
  end if;

  update privado.personas set
    fallos = (p.fallos + 1) % 10,
    bloqueado_hasta = case when p.fallos + 1 >= 10 then now() + interval '15 minutes' end
  where nombre = p_nombre;
  return false;
end $$;

create or replace function privado.es_santa(p_nombre text) returns boolean
language sql stable set search_path = '' as $$
  select exists (select from privado.personas where nombre = p_nombre and es_santa);
$$;

-- Public API. With a wrong password, everything returns null.
create or replace function public.nombres() returns json
language sql stable security definer set search_path = '' as $$
  select json_object_agg(nombre, clave is not null order by es_santa, nombre) from privado.personas;
$$;

create or replace function public.entrar(p_nombre text, p_clave text) returns json
language plpgsql security definer set search_path = '' as $$
begin
  if not privado.validar(p_nombre, p_clave) then return null; end if;
  return json_build_object(
    'regala_a', (select regala_a from privado.personas where nombre = p_nombre),
    'monto', (select monto from privado.ajustes),
    -- Everyone's household and match: only for Santa.
    'personas', case when privado.es_santa(p_nombre) then (
      select json_agg(json_build_object('nombre', nombre, 'hogar', hogar, 'regala_a', regala_a, 'tiene_clave', clave is not null) order by length(hogar), hogar, nombre)
      from privado.personas where not es_santa
    ) end,
    'listas', (
      select json_object_agg(p.nombre, (
        select coalesce(json_agg(json_build_object(
          'id', d.id, 'titulo', d.titulo, 'descripcion', d.descripcion, 'link', d.link
        ) order by d.id), '[]')
        from privado.deseos d where d.persona = p.nombre
      ) order by p.nombre) from privado.personas p where not p.es_santa
    )
  );
end $$;

-- shortcut: whoever enters first with a name chooses its password, fine within a family.
create or replace function public.crear_clave(p_nombre text, p_clave text) returns json
language plpgsql security definer set search_path = '' as $$
begin
  if p_clave is null or length(trim(p_clave)) not between 4 and 50 then
    raise exception 'La contraseña tiene que tener entre 4 y 50 letras o números.';
  end if;
  update privado.personas
  set clave = extensions.crypt(lower(trim(p_clave)), extensions.gen_salt('bf'))
  where nombre = p_nombre and clave is null;
  return public.entrar(p_nombre, p_clave);
end $$;

-- Only Santa can touch a list that is not their own.
create or replace function public.agregar_deseo(
  p_nombre text, p_clave text, p_persona text, p_titulo text, p_descripcion text, p_link text
) returns json
language plpgsql security definer set search_path = '' as $$
begin
  if not privado.validar(p_nombre, p_clave) then return null; end if;
  if p_persona is distinct from p_nombre and not privado.es_santa(p_nombre) then
    raise exception 'Solo podés cambiar tu lista.';
  end if;
  insert into privado.deseos (persona, titulo, descripcion, link)
  values (p_persona, trim(p_titulo), trim(p_descripcion), trim(p_link));
  return public.entrar(p_nombre, p_clave);
end $$;

create or replace function public.borrar_deseo(p_nombre text, p_clave text, p_id bigint) returns json
language plpgsql security definer set search_path = '' as $$
begin
  if not privado.validar(p_nombre, p_clave) then return null; end if;
  delete from privado.deseos where id = p_id and (persona = p_nombre or privado.es_santa(p_nombre));
  return public.entrar(p_nombre, p_clave);
end $$;

-- Santa only. p_hogares is {"person": "household"} with everyone who plays: whoever is missing
-- is deleted, with their wishlist. If the draw fails, nothing is saved.
create or replace function public.guardar_ajustes(
  p_nombre text, p_clave text, p_monto int, p_hogares json, p_sortear boolean
) returns json
language plpgsql security definer set search_path = '' as $$
begin
  if not privado.validar(p_nombre, p_clave) then return null; end if;
  if not privado.es_santa(p_nombre) then raise exception 'Solo para Santa.'; end if;
  if (select count(*) from json_object_keys(p_hogares)) < 2 then
    raise exception 'Tiene que haber al menos dos personas.';
  end if;
  if exists (
    select from json_object_keys(p_hogares) k join privado.personas p on lower(p.nombre) = lower(trim(k)) where p.es_santa
  ) then
    raise exception 'Ese nombre está reservado para Santa.';
  end if;
  if exists (select from json_each_text(p_hogares) where coalesce(trim(value), '') = '') then
    raise exception 'Todas las personas necesitan un hogar.';
  end if;

  update privado.ajustes set monto = p_monto where id;
  delete from privado.personas
  where not es_santa and nombre not in (select json_object_keys(p_hogares));
  insert into privado.personas (nombre, hogar)
  select key, lower(trim(value)) from json_each_text(p_hogares)
  on conflict (nombre) do update set hogar = excluded.hogar;
  if p_sortear then perform privado.sortear(); end if;
  return public.entrar(p_nombre, p_clave);
end $$;

-- Santa only. The person chooses a new password the next time they enter.
create or replace function public.borrar_clave(p_nombre text, p_clave text, p_persona text) returns json
language plpgsql security definer set search_path = '' as $$
begin
  if not privado.validar(p_nombre, p_clave) then return null; end if;
  if not privado.es_santa(p_nombre) then raise exception 'Solo para Santa.'; end if;
  update privado.personas set clave = null, fallos = 0, bloqueado_hasta = null
  where nombre = p_persona and not es_santa;
  return public.entrar(p_nombre, p_clave);
end $$;

grant execute on function
  public.nombres(),
  public.entrar(text, text),
  public.crear_clave(text, text),
  public.agregar_deseo(text, text, text, text, text, text),
  public.borrar_deseo(text, text, bigint),
  public.guardar_ajustes(text, text, int, json, boolean),
  public.borrar_clave(text, text, text)
to anon;

-- Draws only the first time.
select privado.sortear() where not exists (select from privado.personas where regala_a is not null);

-- Who has already chosen a password.
select nombre, clave is not null as ya_entro from privado.personas order by nombre;
