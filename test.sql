-- Checks for setup.sql. Run it in the SQL Editor after setup.sql: it undoes its own changes.
begin;
do $$
declare
  oscar text := 'pan dulce';
  luis text := 'sidra';
  santa text := 'garrapiñada';
  r json;
  wish bigint;
begin
  for i in 1..50 loop
    perform privado.sortear();
    assert (select count(distinct regala_a) = count(*) from privado.personas where not es_santa), 'someone is missing a gift';
    assert not exists (select from privado.personas p join privado.personas q on q.nombre = p.regala_a
      where p.hogar = q.hogar), 'same household';
  end loop;

  update privado.personas set clave = null, fallos = 0, bloqueado_hasta = null;
  assert public.entrar('Oscar', oscar) is null, 'got in without a password';
  assert public.crear_clave('Oscar', ' Pan Dulce ') is not null, 'password not created';
  assert public.crear_clave('Luis', luis) is not null, 'password not created';
  assert public.crear_clave('Oscar', 'another') is null, 'password overwritten';
  assert public.entrar('Oscar', oscar) is not null, 'right password rejected';
  assert not exists (select from privado.personas where clave in (oscar, luis)), 'password not hashed';
  assert public.entrar('Oscar', 'wrong') is null, 'wrong password got in';
  assert public.entrar('Oscar', null) is null, 'null password got in';
  assert public.entrar('Nobody', oscar) is null, 'unknown person got in';
  assert public.agregar_deseo('Oscar', 'wrong', 'Oscar', 'x', '', '') is null, 'wrong password added a wish';

  r := public.agregar_deseo('Oscar', oscar, 'Oscar', ' Book ', '', 'https://example.com');
  wish := (select max(id) from privado.deseos where persona = 'Oscar');
  assert r -> 'listas' -> 'Oscar' -> -1 ->> 'titulo' = 'Book', 'wish not saved';
  assert public.entrar('Luis', luis) -> 'listas' -> 'Oscar' -> -1 ->> 'titulo' = 'Book', 'others cannot see it';

  perform public.borrar_deseo('Luis', luis, wish);
  assert exists (select from privado.deseos where id = wish), 'deleted someone else''s wish';
  perform public.borrar_deseo('Oscar', oscar, wish);
  assert not exists (select from privado.deseos where id = wish), 'wish not deleted';

  begin
    perform public.agregar_deseo('Oscar', oscar, 'Oscar', 'x', '', 'javascript:alert(1)');
    raise exception 'unsafe link accepted';
  exception when check_violation then null;
  end;

  -- Other people cannot do what Santa does.
  assert public.entrar('Luis', luis) ->> 'personas' is null, 'results exposed';
  begin
    perform public.agregar_deseo('Luis', luis, 'Oscar', 'x', '', '');
    assert false, 'edited someone else''s list';
  exception when raise_exception then null;
  end;
  begin
    perform public.guardar_ajustes('Luis', luis, 1, '{}', true);
    assert false, 'changed the settings without being Santa';
  exception when raise_exception then null;
  end;

  begin
    perform public.borrar_clave('Luis', luis, 'Oscar');
    assert false, 'reset a password without being Santa';
  exception when raise_exception then null;
  end;

  assert public.crear_clave('Santa', santa) is not null, 'Santa cannot enter';
  assert public.guardar_ajustes('Santa', 'wrong', 1, '{}', true) is null, 'wrong Santa password got in';
  r := public.guardar_ajustes('Santa', santa, 50000, (
    select json_object_agg(nombre, case nombre when 'Noemi' then ' A ' else hogar end)
    from privado.personas where not es_santa
  ), true);
  assert r ->> 'monto' = '50000', 'amount not saved';
  assert json_array_length(r -> 'personas') = (select count(*) from privado.personas) - 1, 'results missing';
  assert (select hogar = 'a' from privado.personas where nombre = 'Noemi'), 'household not saved';
  assert (select regala_a is null from privado.personas where nombre = 'Santa'), 'Santa is in the draw';
  perform public.agregar_deseo('Santa', santa, 'Luis', 'Socks', '', '');
  wish := (select max(id) from privado.deseos where persona = 'Luis');
  assert wish is not null, 'Santa cannot add a wish';
  perform public.borrar_deseo('Santa', santa, wish);
  assert not exists (select from privado.deseos where id = wish), 'Santa cannot delete a wish';

  -- Miriam leaves and Ana joins.
  r := public.guardar_ajustes('Santa', santa, 50000, (
    select json_object_agg(case nombre when 'Miriam' then 'Ana' else nombre end, hogar)
    from privado.personas where not es_santa
  ), false);
  assert not exists (select from privado.personas where nombre = 'Miriam'), 'person not removed';
  assert public.entrar('Oscar', oscar) is not null, 'the others lost their password';
  r := public.crear_clave('Ana', 'budin');
  assert r is not null and r ->> 'regala_a' is null, 'the new person cannot enter before the draw';
  perform privado.sortear();
  assert public.entrar('Ana', 'budin') ->> 'regala_a' is not null, 'the new person is not in the draw';
  assert (select count(distinct regala_a) = count(*) from privado.personas where not es_santa), 'incomplete draw';
  begin
    perform public.guardar_ajustes('Santa', santa, 1, '{}', false);
    assert false, 'everyone was deleted';
  exception when raise_exception then null;
  end;
  begin
    perform public.guardar_ajustes('Santa', santa, 1, '{"santa": "a", "Luis": "b"}', false);
    assert false, 'a person took Santa name';
  exception when raise_exception then null;
  end;

  -- Everyone in one household: no draw is possible, so nothing changes.
  begin
    perform public.guardar_ajustes('Santa', santa, 1,
      (select json_object_agg(nombre, 'z') from privado.personas where not es_santa), true);
    assert false, 'impossible draw accepted';
  exception when raise_exception then null;
  end;
  assert (select monto = 50000 from privado.ajustes), 'a failed draw changed the settings';

  for i in 1..10 loop perform public.entrar('Oscar', 'wrong'); end loop;
  assert public.entrar('Oscar', oscar) is null, 'not locked after 10 wrong passwords';

  perform public.borrar_clave('Santa', santa, 'Oscar');
  assert public.entrar('Oscar', oscar) is null, 'the old password still works';
  assert public.crear_clave('Oscar', 'nueva') is not null, 'cannot choose a new password';
  perform public.borrar_clave('Santa', santa, 'Santa');
  assert public.entrar('Santa', santa) is not null, 'Santa was left open for anyone to claim';

  assert not has_schema_privilege('anon', 'privado', 'usage'), 'the private schema is exposed';
end $$;
rollback;
