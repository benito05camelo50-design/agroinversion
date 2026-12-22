-- Ejecuta esto UNA vez, cambiando el correo por el tuyo.
-- Después entra a la app con ese correo (pestaña "Crear cuenta de personal"),
-- confirma el correo que te llega y ya tendrás acceso de administrador.
insert into public.staff (email, name, role)
values (lower('TU_CORREO@ejemplo.com'), 'Administrador', 'admin')
on conflict (email) do update set role = 'admin', active = true;
