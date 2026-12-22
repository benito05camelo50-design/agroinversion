# AgroInversión (PWA)

App web instalable (PWA) para participar en proyectos agrícolas. Sitio estático en **GitHub Pages** + base de datos y autenticación en **Supabase**. Sin datos de prueba.

**Accesos**
- **Administrador y ayudantes:** correo + contraseña (Supabase Auth, con confirmación por correo). Solo entran los correos que estén en la tabla `staff`.
- **Clientes:** solo su número de teléfono, sin contraseña ni correo. Para crear cuenta necesitan un código de invitación.

| Puede hacer | Administrador | Ayudante |
|---|:-:|:-:|
| Aprobar o rechazar depósitos, pagar o rechazar retiros | ✓ | ✓ |
| Ver clientes, emitir códigos de recuperación de clave de retiro | ✓ | ✓ |
| Publicar avances y noticias | ✓ | ✓ |
| Crear/editar proyectos, registrar resultados, comisiones, ajustes, tareas diarias | ✓ | |
| Agregar, cambiar o desactivar personal, ver auditoría, código de invitación | ✓ | |

## 1. Supabase (≈10 min)

1. Crea un proyecto en <https://supabase.com>.
2. **SQL Editor → New query**: pega todo `supabase/01_esquema.sql` y ejecuta (**Run**). Se puede ejecutar de nuevo sin problema.
3. Abre `supabase/02_primer_admin.sql`, cambia `TU_CORREO@ejemplo.com` por tu correo y ejecútalo.
4. **Authentication → Providers → Email**: déjalo activado con *Confirm email* encendido.
5. **Authentication → URL Configuration**:
   - *Site URL*: la dirección final de tu app, p. ej. `https://TU-USUARIO.github.io/agroinversion/`
   - *Redirect URLs*: agrega esa misma dirección.
6. **Project Settings → API**: copia *Project URL* y la llave **anon / public**.
7. (Recomendado) **Authentication → SMTP**: configura un correo propio. El correo integrado de Supabase tiene un límite muy bajo de envíos por hora.

> Nunca pongas la llave `service_role` en la app. Solo la `anon`; es pública por diseño y la seguridad vive en la base de datos (todas las tablas están bloqueadas; solo se accede mediante funciones).

## 2. Configurar la app

Edita `config.js`:

```js
window.AGRO_CONFIG = {
  SUPABASE_URL: 'https://xxxxxxxx.supabase.co',
  SUPABASE_ANON_KEY: 'eyJ...'
};
```

## 3. GitHub

1. Crea un repositorio (p. ej. `agroinversion`) y sube todo el contenido de esta carpeta a la rama `main`.
2. **Settings → Pages → Build and deployment → Source: GitHub Actions**.
3. Cada `push` a `main` publica el sitio (pestaña *Actions*). La dirección queda como `https://TU-USUARIO.github.io/agroinversion/`.

## 4. Primer uso

1. Abre la app → **Acceso de administrador o ayudante → Crear cuenta de personal**, con el correo del paso 1.3, y elige una contraseña (mínimo 8 caracteres).
2. Confirma el correo que te llega. Ya entras como administrador.
3. **Ayudantes → Agregar persona**: escribe su correo. Esa persona crea su cuenta con el mismo correo y confirma el suyo. Puedes desactivarla en cualquier momento.
4. **Proyectos → Nuevo proyecto** y **Ajustes** (plazo de retiro, mínimo, comisiones). El **código de invitación** del administrador está en Ajustes; los clientes lo usan para registrarse y cada cliente tiene además su propio código de referido.
5. Los clientes entran a la dirección de la app, se registran con nombre, teléfono, código de invitación y su clave de retiro, y después entran solo con el teléfono.

**Instalar como app:** en Android/Chrome aparece el botón *Instalar app*; en iPhone, Safari → Compartir → *Agregar a pantalla de inicio*.

## Notas de seguridad

- Como los clientes entran solo con su teléfono, **quien conozca un número registrado puede ver el saldo y los movimientos de ese cliente**. Aun así no puede retirar sin la *clave de retiro* (se bloquea 30 minutos tras 5 fallos), y los depósitos solo los acredita el personal tras verificar el comprobante. Si más adelante quieres más protección, se puede agregar un PIN de acceso o un código por SMS.
- Hecha en la base: auditoría encadenada con hash, comprobantes de depósito no reutilizables, referencias únicas, bloqueo de filas en operaciones de dinero.
- Las imágenes de proyectos, avances y noticias van al bucket público `media` de Supabase Storage; solo el personal puede subir.
- Zona horaria de las tareas diarias: Guatemala.

## Archivos

| Archivo | Para qué |
|---|---|
| `index.html`, `styles.css`, `app.js` | Interfaz |
| `api.js` | Conexión con Supabase |
| `config.js` | **Tus datos de Supabase** |
| `sw.js`, `manifest.webmanifest`, `icons/` | PWA (instalable) |
| `vendor/supabase.js` | Cliente de Supabase v2.120.1 incluido localmente |
| `supabase/01_esquema.sql` | Tablas, seguridad y funciones |
| `supabase/02_primer_admin.sql` | Tu usuario administrador |
| `.github/workflows/pages.yml` | Publicación automática |
