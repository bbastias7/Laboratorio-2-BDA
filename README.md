# Plataforma de Logística y Seguimiento de Envíos (Grupo 5)

Aplicación web y API REST para gestionar la logística de última milla: centros de distribución, paquetes, vehículos, repartidores, rutas de reparto y eventos de seguimiento. Un cliente registra paquetes y consulta su seguimiento, un despachador asigna rutas y controla el desempeño, y un repartidor registra entregas exitosas o fallidas. Las reglas de negocio críticas (capacidad de vehículos, reintentos de entrega, auditoría de cambios de destino) se aplican en la base de datos con procedimientos almacenados y triggers.

Esta versión es el **Laboratorio 2** (extiende el Laboratorio 1 con datos geoespaciales): asignación automática del centro por cobertura, validación de entrega por GPS (100 m), rutas equilibradas con clústeres, seguimiento en tiempo real en GeoJSON y mapa de entregas fallidas por comuna. Ver [Funcionalidades del Laboratorio 2](#funcionalidades-del-laboratorio-2).

## Arquitectura y tecnologías

```
Frontend React (Vite, :5173) / curl
        |  HTTP + JWT (Bearer)        ^ login (código + PKCE)
        v                             |
+-----------------------------------------------+        +------------------+
| Backend Spring Boot 4.1.1 (Java 21)           |  JWKS  | Keycloak 26      |
| controllers -> services -> repositories       |<------>| realm logistica-g5|
| (JdbcTemplate, sin ORM)                       |        +------------------+
+----------------------+------------------------+
                       | JDBC
                       v
        PostgreSQL + PostGIS (logistica_g5)
   tablas, procedimientos, triggers, vistas materializadas,
   columnas geoespaciales con índices GIST
```

- Frontend: React 18 + Vite + React Router, `keycloak-js` (flujo de código con PKCE, cliente `logistica-web`) y GSAP para la animación del seguimiento y Leaflet 1.9 con react-leaflet 4 para los mapas (teselas de OpenStreetMap, requieren Internet). Un solo diseño responsive con modo claro y oscuro para los tres roles.
- Backend: Spring Boot 4.1.1, Java 21, Spring JDBC (`JdbcTemplate`), Bean Validation, Lombok.
- Seguridad: Spring Security como Resource Server OAuth2. Valida los JWT de Keycloak (firma por JWKS, `issuer` y audiencia `logistica-api`). El `sub` del token se vincula a `usuario.keycloak_id` y el rol del token debe coincidir con el rol del perfil local.
- Base de datos: PostgreSQL 16 con PostGIS 3.4 (imagen `imresamu/postgis:16-3.4`, ver paso 2).
- Identidad: Keycloak (realm `logistica-g5`).

Estructura del repositorio:

| Ruta | Contenido |
|---|---|
| `backend/` | Código fuente Spring Boot, `mvnw`, `pom.xml` y `tests/` (pruebas de reglas e integración) |
| `database/` | Scripts SQL por etapas (`01` esquema con PostGIS, `02` vista materializada, `03` procedimientos, `04` triggers, `05` datos iniciales, `06` comunas, `07` reglas geoespaciales del Lab 2) y `dump-demo.sql` |
| `createDatabase.sql` | Instalación completa: equivale a `database/01` a `07` en una sola transacción |
| `docker-compose.yml` | PostgreSQL con PostGIS y Keycloak con el realm importado |
| `frontend/` | Aplicación web React + Vite (`src/`, `design/` con el sistema de diseño, `tokens/`, `.env.example`) |
| `keycloak/` | Export del realm (`logistica-g5-realm.json`) y script para Windows (`start-keycloak.ps1`) |

La API permite el origen del frontend mediante la variable `CORS_ORIGINS` (por defecto `http://localhost:5173`).

## Requisitos previos

| Herramienta | Versión | Uso |
|---|---|---|
| JDK | 21 o superior | Compilar y ejecutar el backend (Maven se descarga con `mvnw`) |
| Docker con Compose v2 (`docker compose`) | Cualquier versión reciente | PostgreSQL con PostGIS y Keycloak (no se necesita instalar PostgreSQL ni `psql`: vienen en el contenedor) |
| `curl` | Cualquiera | Verificación rápida |
| Node.js | 18, 20 o 22 y superiores (el campo `engines` de Vite 6 exige `^18 || ^20 || >=22`); verificado con 25 | Ejecutar y compilar el frontend (incluye `npm`) |
| Python 3 | 3.8 o superior | Solo para las pruebas `verify_api.py`, `verify_lab2.py` y `concurrencia.py` de `backend/tests` |

Puertos usados por defecto: PostgreSQL 5432, backend 8080, Keycloak 8081, frontend 5173 (los dos primeros del contenedor se pueden cambiar con `DB_PORT` y `KC_PORT`, paso 2).

## Manual de instalación y despliegue

### 1. Clonar el repositorio

```bash
git clone https://github.com/bbastias7/Laboratorio-2-BDA.git
cd Laboratorio-2-BDA
```

### 2. Levantar PostgreSQL con PostGIS y Keycloak

Desde la raíz del repositorio (el mismo comando en bash y en PowerShell):

```bash
docker compose up -d
```

`docker-compose.yml` define dos servicios:

| Servicio | Imagen | Puerto del anfitrión | Contenido |
|---|---|---|---|
| `db` | `imresamu/postgis:16-3.4` | 5432 | PostgreSQL 16 con PostGIS 3.4, base `logistica_g5`, usuario y contraseña `logistica` |
| `keycloak` | `quay.io/keycloak/keycloak:26.4` | 8081 | Keycloak en modo desarrollo con el realm `logistica-g5` importado desde `keycloak/logistica-g5-realm.json` |

Se usa `imresamu/postgis` y no `postgis/postgis` porque esta última solo publica imágenes `amd64`; la primera es multiarquitectura (`amd64` y `arm64`) y funciona igual en Apple Silicon, Windows y Linux. Ambas incluyen la misma extensión PostGIS.

**Carga automática de la base.** Al iniciar con un volumen vacío, PostgreSQL ejecuta `createDatabase.sql` (montado en `docker-entrypoint-initdb.d`) con `ON_ERROR_STOP=1`: instala la extensión `postgis`, crea las tablas, las vistas materializadas, los procedimientos y los triggers, y carga los datos de demostración (7 perfiles de usuario, 3 centros de distribución con su cobertura, 4 repartidores, 3 vehículos, 23 paquetes con destino georreferenciado y 35 comunas). **Este script se ejecuta solo la primera vez**: si cambia los scripts SQL o quiere volver al estado inicial, elimine también el volumen y vuelva a levantar:

```bash
docker compose down -v
docker compose up -d
```

(`-v` borra los datos de la base; `docker compose down` sin `-v` los conserva.)

**Esperar a que esté listo.** El servicio `db` queda `healthy` cuando terminó la carga. Compruébelo con:

```bash
docker compose ps
```

Debe mostrar `db` en `Up ... (healthy)` y `keycloak` en `Up`. Keycloak tarda entre 15 y 30 segundos más. Compruebe el realm (en PowerShell escriba `curl.exe`, porque `curl` es un alias de `Invoke-WebRequest`):

```bash
curl -s http://localhost:8081/realms/logistica-g5/.well-known/openid-configuration
```

Debe responder un JSON con `"issuer":"http://localhost:8081/realms/logistica-g5"`. Si la carga de la base falló, `docker compose logs db` muestra el error SQL.

**Puertos ocupados.** Si el 5432 o el 8081 están en uso, cambie el puerto del anfitrión con las variables `DB_PORT` y `KC_PORT`. La sintaxis de variables difiere según el terminal:

```bash
DB_PORT=55432 KC_PORT=8082 docker compose up -d
```

```powershell
$env:DB_PORT='55432'; $env:KC_PORT='8082'; docker compose up -d
```

Después defina `DB_PORT=55432` para el backend (paso 5) y use `KC_PORT` también en `KEYCLOAK_ISSUER`, `KEYCLOAK_BASE_URL` y las variables `VITE_*` del frontend: el `issuer` del token debe coincidir exactamente con `KEYCLOAK_ISSUER`, y `KC_HOSTNAME` ya se fija con `KC_PORT`. Si usa los mismos valores en cada comando de `docker compose`, no se recrean los contenedores.

### 3. Verificar la base de datos

**Conectarse y ejecutar SQL.** El cliente `psql` viene dentro del contenedor, así que no necesita instalarlo:

```bash
docker compose exec db psql -U logistica -d logistica_g5
```

Para ejecutar un archivo de este repositorio, cópielo al contenedor y ejecútelo (funciona igual en bash y PowerShell; el operador `<` no existe en PowerShell). Las aserciones espaciales (extensión PostGIS, un índice GIST por cada columna geométrica, coordenadas dentro de Santiago, destinos dentro de la cobertura de su centro y de una comuna) deben terminar con `Pruebas espaciales aprobadas`:

```bash
docker compose cp backend/tests/espacial.sql db:/tmp/espacial.sql
docker compose exec -T db psql -U logistica -d logistica_g5 -v ON_ERROR_STOP=1 -f /tmp/espacial.sql
```

Las pruebas de reglas de negocio (triggers de Lab 1) corren en transacciones que terminan en `ROLLBACK`, por lo que no dejan datos; deben imprimir tres mensajes `... aprobadas`:

```bash
docker compose cp backend/tests/reglas.sql db:/tmp/reglas.sql
docker compose exec -T db psql -U logistica -d logistica_g5 -f /tmp/reglas.sql
```

Las reglas del Laboratorio 2 (cobertura, GPS a 100 m, rutas equilibradas y reporte por comuna) deben terminar con `Pruebas de reglas Lab 2 aprobadas`. Ejecútelas sobre la base recién instalada:

```bash
docker compose cp backend/tests/reglas-lab2.sql db:/tmp/reglas-lab2.sql
docker compose exec -T db psql -U logistica -d logistica_g5 -f /tmp/reglas-lab2.sql
```

`createDatabase.sql` solo debe ejecutarse sobre una base vacía, y ya lo hace el contenedor al iniciar.

### Alternativa: restaurar el dump de demostración

`database/dump-demo.sql` es un dump completo generado con `pg_dump` de PostgreSQL 16 sobre una base PostGIS nueva cargada con `createDatabase.sql`: incluye la extensión `postgis`, el esquema con columnas y índices espaciales, procedimientos, triggers, vista materializada, secuencias y los datos de demostración (incluidas las 35 comunas). No contiene datos de las pruebas de integración ni cuentas reales.

**Requiere una base con PostGIS disponible** (por ejemplo, la imagen del paso 2) y un usuario que pueda ejecutar `CREATE EXTENSION postgis` (el usuario `logistica` del contenedor lo es). Restáurelo en una **base vacía distinta de la del paso 2**, que ya está cargada; no lo use sobre una base con datos que quiera conservar:

```bash
docker compose exec -T db psql -U logistica -d postgres -c "CREATE DATABASE logistica_demo OWNER logistica;"
docker compose cp database/dump-demo.sql db:/tmp/dump-demo.sql
docker compose exec -T db psql -X -U logistica -d logistica_demo -v ON_ERROR_STOP=1 -f /tmp/dump-demo.sql
```

Para usarla desde el backend, defina `DB_NAME=logistica_demo` (paso 5). El dump no crea roles ni la base, no incluye contraseñas de PostgreSQL ni el realm de Keycloak; este último se importa con el paso 2 (`keycloak/logistica-g5-realm.json`) y contiene las cuentas de demostración correspondientes. Para restaurar con un `psql` local en lugar del contenedor, use un cliente 16 o posterior.

Comprobación de la restauración:

```sql
SELECT count(*) FROM usuario;              -- 7
SELECT count(*) FROM centro_distribucion;  -- 3
SELECT count(*) FROM paquete;              -- 23
SELECT count(*) FROM comuna;               -- 35
```

### 4. Solución de problemas de Keycloak

**«HTTPS required».** Si la comprobación del paso 2 responde `{"error":"invalid_request","error_description":"HTTPS required"}`, el realm exige HTTPS para solicitudes que Keycloak no reconoce como locales (puede ocurrir en Docker Desktop). Solo para desarrollo local, desactive esa exigencia en el realm ya importado (no modifica el archivo JSON):

```bash
docker compose exec keycloak /opt/keycloak/bin/kcadm.sh config credentials --server http://localhost:8080 --realm master --user admin --password admin
docker compose exec keycloak /opt/keycloak/bin/kcadm.sh update realms/logistica-g5 -s sslRequired=NONE
```

(Los mismos dos comandos sirven en PowerShell.) El ajuste se guarda en el contenedor: si lo recrea, repítalo. En la verificación de este laboratorio (Docker Desktop en macOS) no fue necesario.

**Si ya había importado una versión anterior del realm** (por ejemplo la del Laboratorio 1, sin `repartidor3` y `repartidor4`), Keycloak no vuelve a importarlo: recree el contenedor con `docker compose rm -sf keycloak` y luego `docker compose up -d` (los datos de la base no se tocan). La consola de administración de Keycloak está en `http://localhost:8081` (usuario `admin`, contraseña `admin`, definidos en `docker-compose.yml`).

Alternativa en Windows sin Docker para Keycloak: `keycloak/start-keycloak.ps1` importa el realm y lo inicia en el puerto 8081 desde una distribución local, que por defecto debe estar en `..\..\Herramientas\keycloak-26.6.1` relativo a la carpeta `keycloak/` (parámetro `-KeycloakHome` para otra ruta, `-Port` para otro puerto). La base de datos sigue levantándose con `docker compose up -d db`.

```powershell
powershell -ExecutionPolicy Bypass -File keycloak/start-keycloak.ps1 -KeycloakHome C:\ruta\keycloak-26.6.1
```

### 5. Variables de entorno del backend

Todas son opcionales; los valores por defecto sirven para el despliegue de los pasos anteriores.

| Variable | Valor por defecto | Descripción |
|---|---|---|
| `SERVER_PORT` | `8080` | Puerto HTTP de la API |
| `DB_HOST` | `localhost` | Servidor PostgreSQL |
| `DB_PORT` | `5432` | Puerto PostgreSQL |
| `DB_NAME` | `logistica_g5` | Nombre de la base |
| `DB_USER` | `logistica` | Usuario de la base |
| `DB_PASSWORD` | `logistica` | Contraseña de la base |
| `KEYCLOAK_ISSUER` | `http://localhost:8081/realms/logistica-g5` | Issuer esperado en los JWT; de él se obtienen las claves públicas |
| `KEYCLOAK_AUDIENCE` | `logistica-api` | Audiencia exigida en los JWT |
| `CORS_ORIGINS` | `http://localhost:5173` | Orígenes permitidos, separados por coma |
| `KEYCLOAK_BASE_URL` | `http://localhost:8081` | URL base de Keycloak que usa el backend para su API de administración (registro de clientes) |
| `KEYCLOAK_REALM` | `logistica-g5` | Realm donde se crean las cuentas registradas |
| `KEYCLOAK_ADMIN_CLIENT_ID` | `logistica-admin` | Cliente confidencial (cuenta de servicio) con el que el backend crea usuarios |
| `KEYCLOAK_ADMIN_CLIENT_SECRET` | `logistica-admin-dev-secret` | Secreto de ese cliente. El valor por defecto es solo de desarrollo y está en el JSON del realm: cámbielo en cualquier otro entorno |
| `REFRESH_CRON` | `0 0 3 * * *` | Cron (zona `America/Santiago`) del refresco diario de la vista materializada |

Ejemplo con puertos distintos a los de defecto (Linux/macOS):

```bash
export DB_PORT=5433 KEYCLOAK_ISSUER=http://localhost:8081/realms/logistica-g5
```

En PowerShell: `$env:DB_PORT='5433'`.

### 6. Compilar y ejecutar el backend

Desde `backend/` (requiere JDK 21 o superior; verifique con `java -version`):

```bash
cd backend
chmod +x mvnw          # solo Linux/macOS: Git puede no conservar el permiso de ejecución
./mvnw spring-boot:run
```

En Windows use `mvnw.cmd spring-boot:run`. Alternativa sin `chmod`: `sh mvnw spring-boot:run`.

Para generar y ejecutar el JAR:

```bash
./mvnw package                                  # compila y ejecuta las pruebas unitarias
java -jar target/demo-0.0.1-SNAPSHOT.jar
```

La API queda disponible en `http://localhost:8080` (o el valor de `SERVER_PORT`). La primera ejecución descarga dependencias de Maven y puede tardar algunos minutos.

### 7. Instalar y ejecutar el frontend

Requiere Node.js (ver requisitos), Keycloak y el backend en ejecución. Desde la raíz del repositorio:

```bash
cd frontend
npm install            # o `npm ci` para instalar exactamente lo fijado en package-lock.json
cp .env.example .env   # en PowerShell: Copy-Item .env.example .env
npm run dev
```

Abra `http://localhost:5173`. El puerto 5173 es obligatorio: el cliente `logistica-web` del realm solo acepta `http://localhost:5173/*` como URI de redirección y origen web, y `CORS_ORIGINS` del backend lo permite por defecto. Vite está configurado con `strictPort`, de modo que falla si el puerto está ocupado en lugar de usar otro.

Variables de `.env` (todas opcionales; los valores por defecto sirven para los pasos anteriores):

| Variable | Valor por defecto | Descripción |
|---|---|---|
| `VITE_API_URL` | `http://localhost:8080` | URL base del backend (sin `/api`) |
| `VITE_KEYCLOAK_URL` | `http://localhost:8081` | URL de Keycloak |
| `VITE_KEYCLOAK_REALM` | `logistica-g5` | Realm |
| `VITE_KEYCLOAK_CLIENT` | `logistica-web` | Cliente público del realm para el frontend |

Si cambió los puertos del backend o de Keycloak (por ejemplo `SERVER_PORT=58080`), ajuste `VITE_API_URL` y `VITE_KEYCLOAK_URL`; el `issuer` de Keycloak debe seguir coincidiendo con `KEYCLOAK_ISSUER` (paso 2). Las variables `VITE_*` se leen al iniciar `npm run dev` o `npm run build`: reinicie el comando después de cambiarlas.

Versión de producción (también en el puerto 5173):

```bash
npm run build          # genera frontend/dist
npm run preview        # sirve dist en http://localhost:5173
```

`dist/` es estático y puede servirse con cualquier servidor web, siempre desde el origen `http://localhost:5173` mientras el realm no se modifique. La pantalla de inicio de sesión es la página de Keycloak (en inglés, sin tema propio).

### 8. Verificación rápida

Sin token, la API rechaza la solicitud:

```bash
curl -i http://localhost:8080/api/auth/me
# HTTP/1.1 401   {"error":"No autenticado"}
```

Obtenga un token (flujo de contraseña con el cliente público `logistica-cli`) y consulte el perfil:

```bash
TOKEN=$(curl -s -X POST http://localhost:8081/realms/logistica-g5/protocol/openid-connect/token \
  -d grant_type=password -d client_id=logistica-cli \
  -d username=despachador@grupo5.cl -d 'password=Grupo5Demo!' \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])')

curl -s http://localhost:8080/api/auth/me -H "Authorization: Bearer $TOKEN"
```

En PowerShell:

```powershell
curl.exe -i http://localhost:8080/api/auth/me

$body = @{ grant_type = 'password'; client_id = 'logistica-cli'; username = 'despachador@grupo5.cl'; password = 'Grupo5Demo!' }
$token = (Invoke-RestMethod -Method Post -Uri http://localhost:8081/realms/logistica-g5/protocol/openid-connect/token -Body $body).access_token
Invoke-RestMethod http://localhost:8080/api/auth/me -Headers @{ Authorization = "Bearer $token" }
```

Respuesta esperada:

```json
{"usuarioId":1,"nombre":"despachador","email":"despachador@grupo5.cl","rol":"despachador","keycloakId":"50000000-0000-4000-8000-000000000001"}
```

Si obtiene 401 con un token válido, revise que `KEYCLOAK_ISSUER` sea idéntico al `issuer` del token. Si obtiene 403 al pedir el token o `HTTPS required`, vea la solución de problemas del paso 4.

## Uso del frontend

Al abrir `http://localhost:5173` se ve la página de inicio con el campo de código. Una persona nueva puede usar «Crear cuenta» (`/registro`): ingresa nombre, correo, contraseña (mínimo 8 caracteres) y la confirmación; el formulario valida cada campo antes de enviar. Al terminar, la pantalla de confirmación ofrece «Ingresar», que abre el inicio de sesión de Keycloak, y la cuenta queda con el rol `cliente` (no se puede elegir otro). Si el correo ya está registrado, el formulario lo indica junto al campo. «Ingresar» lleva a la página de inicio de sesión de Keycloak (el usuario es el correo completo, por ejemplo `cliente1@grupo5.cl`); al volver, cada rol llega a su pantalla inicial. Los envíos nuevos tienen un código `G5-` seguido de 32 caracteres hexadecimales; en pantalla se muestra abreviado en las listas y agrupado en bloques de cuatro en los detalles. El código real es el que se copia y se envía a la API, y el campo de seguimiento acepta códigos pegados con o sin espacios.

| Usuario de prueba | Qué puede hacer |
|---|---|
| `cliente1@grupo5.cl`, `cliente2@grupo5.cl` | Ver sus envíos (los datos de demostración son de `cliente1`), crear un envío marcando el destino en el mapa y copiar su código, cambiar la dirección de destino (bloqueado en estados finales) y rastrear sus propios paquetes |
| `repartidor1@grupo5.cl` a `repartidor4@grupo5.cl` | Ver sus entregas por ruta, ver la ruta en el mapa, reportar la posición del vehículo, marcar una entrega (con GPS a menos de 100 m) o registrar una fallida |
| `despachador@grupo5.cl` | Panel de operación, mapa de comunas, coberturas y centros («Mapa»), generar y seguir rutas («Rutas en mapa»), mapa de entregas fallidas en «Reportes», asignar una ruta con control de capacidad, mantenedores de usuarios, centros, vehículos, repartidores, rutas, asignaciones, eventos y paquetes, auditoría de solo lectura, y reportes de rendimiento con alertas bajo el umbral y refresco de la vista materializada |

En los mantenedores del despachador cada tabla se pagina en el servidor (15 registros por página, con «Anterior», «Siguiente» y «Página X de Y») y ofrece los filtros del recurso: por ejemplo, rol y búsqueda por nombre o correo en usuarios; estado, centro y búsqueda por código o destino en paquetes; centro y repartidor en rutas. Los filtros y la búsqueda se aplican en la base de datos y el contador muestra el total filtrado.

Cualquier rol puede rastrear un envío por código en «Rastrear». Un cliente que abre una pantalla de otro rol ve el aviso «No tienes acceso a esta sección». Las cifras de rendimiento provienen de una vista materializada que se refresca cada día a las 03:00 o desde «Refrescar vista»; la API no informa la fecha del último refresco.

## Usuarios de prueba

Definidos en el realm y enlazados por `sub` a los perfiles creados por `createDatabase.sql`. Contraseña de todos: `Grupo5Demo!`.

| Usuario (correo) | Rol |
|---|---|
| `despachador@grupo5.cl` | despachador |
| `repartidor1@grupo5.cl` | repartidor |
| `repartidor2@grupo5.cl` | repartidor |
| `repartidor3@grupo5.cl` | repartidor |
| `repartidor4@grupo5.cl` | repartidor |
| `cliente1@grupo5.cl` | cliente |
| `cliente2@grupo5.cl` | cliente |

El realm define también los clientes `logistica-web` (público, flujo de código; para el frontend), `logistica-cli` (público, flujo de contraseña; para pruebas con `curl`), `logistica-api` (audiencia) y `logistica-admin` (confidencial, solo cuenta de servicio con `client_credentials`: el backend lo usa para crear, actualizar, cambiar de rol y eliminar usuarios (registro de clientes y gestión del personal); tiene únicamente los roles `manage-users` y `view-realm` de `realm-management`). El registro propio de Keycloak sigue desactivado (`registrationAllowed: false`): las cuentas se crean solo a través de `POST /api/auth/registro` (clientes) o `POST /api/usuarios` (despachador). Consola de administración de Keycloak: `http://localhost:8081` (usuario `admin`, contraseña `admin` definidos en `docker-compose.yml`).

## Roles y permisos (RBAC)

Los roles son roles de realm de Keycloak (`cliente`, `repartidor`, `despachador`). Además, los datos se filtran por propietario: un cliente solo ve sus paquetes y un repartidor solo sus rutas y entregas.

| Rol | Permisos |
|---|---|
| `cliente` | Registrar paquetes propios, ver sus paquetes y su seguimiento, cambiar la dirección de destino de sus paquetes (si no están en estado final), consultar centros de distribución y mapa |
| `repartidor` | Ver sus rutas y entregas asignadas (`/api/entregas`), registrar entrega exitosa o fallida, consultar centros de distribución |
| `despachador` | Administración completa: mapa, usuarios, repartidores, vehículos, centros, rutas, asignación de rutas, paquetes, eventos, auditoría y reportes |

## Datos geoespaciales

La base usa PostGIS 3.4. Convenciones que deben respetar todas las consultas y endpoints:

- **SRID 4326** (WGS 84, grados) en todas las columnas `geometry(<tipo>, 4326)`.
- **Orden de coordenadas `[lng, lat]`** (x, y), tanto en SQL (`ST_MakePoint(lng, lat)`) como en GeoJSON. Leaflet usa `[lat, lng]`, pero su capa GeoJSON hace la conversión; solo hay que invertir a mano si se pasan coordenadas sueltas.
- **Metros con `::geography`**: las distancias y áreas se calculan con `ST_Distance(a::geography, b::geography)` y `ST_Area(g::geography)`. Sobre `geometry` 4326 el resultado estaría en grados.
- **Un índice GIST por cada columna geométrica** (verificado por `backend/tests/espacial.sql`).

| Tabla.columna | Tipo | Notas |
|---|---|---|
| `centro_distribucion.ubicacion` | `Point` | Nula en centros creados desde el CRUD sin coordenadas |
| `centro_distribucion.cobertura` | `MultiPolygon` | Zona atendida por el centro |
| `paquete.ubicacion_destino` | `Point` | Destino georreferenciado |
| `paquete.ubicacion_entrega` | `Point` | Lugar donde se registró la entrega |
| `ruta.trazado` | `LineString` | Recorrido planificado o real |
| `comuna(id, nombre, geom)` | `MultiPolygon` | 35 comunas del Gran Santiago |
| `posicion_vehiculo(id, vehiculo_id, ubicacion, registrada_at)` | `Point` | Posiciones GPS de los vehículos |

Entrada de un punto GeoJSON: `ST_SetSRID(ST_GeomFromGeoJSON(?), 4326)`; salida: `ST_AsGeoJSON(geom, 6)`. En el backend, `com.example.demo.geo.GeoJson` valida un `Point` recibido (tipo, dos coordenadas finitas, longitud entre -180 y 180, latitud entre -90 y 90; un error responde 400) y arma `FeatureCollection` en SQL (`GeoJson.featureCollection`).

**Origen de las comunas** (`database/06-comunas.sql`): Biblioteca del Congreso Nacional de Chile (BCN), «División comunal» (`comunas_final`, shapefile). Se filtraron las comunas de la provincia de Santiago más Padre Hurtado, San Bernardo y Calera de Tango, se simplificaron los bordes a 10 m y se transformaron a EPSG:4326. Son datos **referenciales**, no límites oficiales para fines legales o catastrales. Las coordenadas de centros y paquetes del seed son datos de demostración.

## Funcionalidades del Laboratorio 2

Todas las coordenadas son GeoJSON `[lng, lat]`. Los ejemplos son de una ejecución real sobre una base recién instalada; identificadores, códigos y fechas varían. Cada `TOKEN` corresponde al usuario indicado (paso 8).

### 1. Centro asignado por cobertura (`crear_envio`)

El procedimiento busca con `ST_Contains` el centro cuya cobertura contiene el destino. (`cliente1@grupo5.cl`)

```bash
curl -s -X POST http://localhost:8080/api/paquete \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"peso":2.5,"volumen":0.4,"direccionDestino":"Av. Providencia 1234, Santiago","ubicacionDestino":{"type":"Point","coordinates":[-70.62,-33.43]},"fechaCompromiso":"2027-03-10T18:00:00"}'
```

```json
{"paqueteId":24,"usuarioClienteId":4,"centroDistId":1,"paqueteOrigenId":null,"codigo":"G5-f9d96cac7a454866bd442f7d2302b69b","estado":"Registrado","peso":2.5,"volumen":0.4,"direccionDestino":"Av. Providencia 1234, Santiago","intentos":0,"fechaCompromiso":"2027-03-10T18:00:00","despachadoAt":null,"entregadoAt":null,"fechaReprogramada":null}
```

Estado 201. Fuera de cobertura (por ejemplo `[-70.0,-33.0]`) responde 422 `{"error":"La dirección está fuera de las zonas de cobertura"}`. Un despachador debe enviar además `usuarioClienteId`.

### 2. Entrega validada por GPS (trigger `validar_entrega_gps`)

Un trigger impide pasar a `Entregado` sin ubicación o a más de 100 m del destino (`ST_Distance` sobre `geography`). (repartidor de la ruta)

```bash
curl -s -X PATCH http://localhost:8080/api/paquete/24/entregado \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"rutaId":13,"ubicacion":{"type":"Point","coordinates":[-70.62,-33.4296]}}'
```

Estado 200 con el paquete en `Entregado`. Desde `[-70.65,-33.445]` responde 422 `{"error":"Entrega rechazada: estás a 3248 m del destino (máximo 100 m)"}`. El mantenedor de asignaciones del despachador ya no puede marcar `Entregado` (422): la entrega la registra el repartidor.

### 3. Rutas equilibradas (`planificar_rutas`, `ST_ClusterKMeans`)

Agrupa los paquetes pendientes del centro en una ruta por vehículo libre, respetando peso y volumen. (`despachador@grupo5.cl`)

```bash
curl -s -X POST http://localhost:8080/api/ruta/optimizar \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -d '{"centroDistId":1}'
```

```json
{"sinAsignar":0,"type":"FeatureCollection","features":[
  {"type":"Feature","geometry":{"type":"LineString","coordinates":[[-70.65,-33.445],[-70.62,-33.43],"..."]},
   "properties":{"tipo":"ruta","rutaId":13,"patente":"G5-RUTA-2","repartidor":"repartidor3","distanciaMetros":8894}},
  {"type":"Feature","geometry":{"type":"Point","coordinates":[-70.6075,-33.4225]},
   "properties":{"tipo":"parada","orden":3,"codigo":"G5-GEO-01","rutaId":13,"direccion":"Av. Providencia 2124, Providencia"}}
]}
```

Estado 201. `sinAsignar` cuenta los paquetes que no cupieron. Responde 409 si no quedan paquetes pendientes o vehículos y repartidores libres.

### 4. Seguimiento en tiempo real

El repartidor reporta la posición de su vehículo:

```bash
curl -i -X POST http://localhost:8080/api/vehiculos/2/posicion \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"ubicacion":{"type":"Point","coordinates":[-70.65,-33.445]}}'
# HTTP/1.1 201 (sin cuerpo)
```

El despachador (o el repartidor de la ruta) consulta la ruta restante; la aplicación web la refresca cada 10 segundos:

```bash
curl -s http://localhost:8080/api/ruta/13/seguimiento -H "Authorization: Bearer $TOKEN"
```

```json
{"type":"FeatureCollection","distanciaRestanteMetros":8894,"features":[
  {"type":"Feature","geometry":{"type":"Point","coordinates":[-70.65,-33.445]},"properties":{"tipo":"vehiculo"}},
  {"type":"Feature","geometry":{"type":"LineString","coordinates":[[-70.65,-33.445],[-70.62,-33.43],"..."]},"properties":{"tipo":"restante","distanciaMetros":8894}},
  {"type":"Feature","geometry":{"type":"Point","coordinates":[-70.62,-33.43]},"properties":{"tipo":"parada","orden":1,"codigo":"G5-f9d96cac7a454866bd442f7d2302b69b","direccion":"Av. Providencia 1234, Santiago","paqueteId":24,"distanciaMetros":3248}}
]}
```

Las distancias son en línea recta entre paradas (no siguen la red de calles).

### 5. Entregas fallidas por comuna (`mv_entregas_fallidas_comuna`)

Vista materializada con índice GIST; se actualiza con `POST /reportes/refrescar` o el refresco diario. (`despachador@grupo5.cl`)

```bash
curl -s -X POST http://localhost:8080/api/reportes/refrescar -H "Authorization: Bearer $TOKEN"
curl -s http://localhost:8080/api/reportes/entregas-fallidas -H "Authorization: Bearer $TOKEN"
```

Devuelve una `FeatureCollection` con un `MultiPolygon` por comuna y las propiedades `comuna`, `fallidas`, `intentos` y `tasaFallo` (%).

### Limitaciones

- El cambio de dirección desde la web no pide un punto nuevo: se conserva la ubicación anterior. Por API puede enviarse `ubicacionDestino` en `PATCH /paquete/{id}/direccion`.
- En computadores sin GPS, la posición del repartidor se marca haciendo clic en el mapa.

## Documentación de la API

URL base: `http://localhost:8080/api`. Todas las rutas requieren el encabezado `Authorization: Bearer <token>`, salvo `POST /auth/registro`, que es público. Los cuerpos y respuestas son JSON; las fechas usan formato ISO local (`2026-11-10T18:00:00`, zona `America/Santiago`).

### Endpoints principales

| Método | Ruta | Rol | Descripción |
|---|---|---|---|
| POST | `/auth/registro` | público | Registro propio de un cliente: crea la cuenta en Keycloak y su perfil (rol siempre `cliente`) |
| GET | `/auth/me` | autenticado | Perfil del usuario del token |
| GET | `/paquete` | autenticado | Lista paquetes visibles para el rol. Filtros opcionales `estado`, `centroId`, `q` (código o dirección); paginable |
| GET | `/paquete/{id}` | autenticado | Detalle de un paquete visible |
| POST | `/paquete` | cliente, despachador | Registra un paquete; el centro se asigna según la cobertura que contiene `ubicacionDestino` |
| PUT | `/paquete/{id}` | despachador | Actualiza un paquete |
| DELETE | `/paquete/{id}` | despachador | Elimina un paquete |
| PATCH | `/paquete/{id}/direccion` | cliente, despachador | Cambia la dirección de destino (queda auditada) |
| POST | `/paquete/{id}/entrega-fallida` | repartidor | Registra un intento fallido (procedimiento `registrar_entrega_fallida`) |
| PATCH | `/paquete/{id}/entregado` | repartidor | Registra la entrega si `ubicacion` está a 100 m o menos del destino |
| POST | `/ruta/optimizar` | despachador | Genera rutas equilibradas por vehículo (procedimiento `planificar_rutas`) |
| GET | `/ruta/{id}/seguimiento` | despachador, repartidor | GeoJSON: vehículo, paradas pendientes, ruta restante y distancia |
| POST | `/vehiculos/{id}/posicion` | repartidor | Registra la posición GPS de su vehículo |
| GET | `/reportes/entregas-fallidas` | despachador | GeoJSON de comunas con intentos fallidos y tasa de fallo |
| GET | `/tracking/{codigo}` | autenticado | Línea de tiempo del paquete por código de seguimiento |
| GET | `/ruta`, `/ruta/{id}` | despachador, repartidor | Lista o detalle de rutas visibles |
| POST | `/ruta/asignar` | despachador | Crea una ruta y asigna paquetes (procedimiento `asignar_ruta`) |
| POST, PUT, DELETE | `/ruta`, `/ruta/{id}` | despachador | CRUD de rutas |
| GET | `/entregas?soloPendientes=false` | repartidor | Entregas del repartidor autenticado |
| GET | `/centrodistribucion`, `/centrodistribucion/{id}` | autenticado | Consulta de centros |
| POST, PUT, DELETE | `/centrodistribucion`, `/centrodistribucion/{id}` | despachador | CRUD de centros |
| GET, POST, PUT, DELETE | `/vehiculos`, `/vehiculos/{id}` | despachador | CRUD de vehículos |
| GET, POST, PUT, DELETE | `/repartidor`, `/repartidor/{id}` | despachador | CRUD de repartidores |
| GET, POST, PUT, DELETE | `/usuarios`, `/usuarios/{id}` | despachador | CRUD de usuarios, sincronizado con Keycloak (crea la cuenta con contraseña temporal, cambia el rol y elimina la cuenta; ver «Crear una cuenta del personal»). Además `GET /usuarios/email?correo=`, `/usuarios/find?nombre=`, `/usuarios/rol/{rol}` |
| GET, POST, PUT, DELETE | `/eventoseguimiento`, `/eventoseguimiento/{id}` | despachador | CRUD de eventos de seguimiento |
| GET, POST, PUT, DELETE | `/rutapaquete`, `/rutapaquete/{rutaId}/{paqueteId}` | despachador | CRUD de la relación ruta-paquete |
| GET | `/auditoria`, `/auditoria/{id}` | despachador | Auditoría de cambios de dirección (solo lectura; inmutable) |
| GET | `/reportes/rendimiento` | despachador | Rendimiento por centro y repartidor (vista materializada) |
| GET | `/reportes/alertas?umbral=85` | despachador | Repartidores y centros bajo el umbral de entregas a tiempo (%) |
| POST | `/reportes/refrescar` | despachador | Refresca la vista materializada |
| GET | `/mapa/centros` | autenticado | GeoJSON `FeatureCollection` con un `Point` por centro y un `MultiPolygon` por cobertura |
| GET | `/mapa/comunas` | autenticado | GeoJSON `FeatureCollection` con las comunas (`MultiPolygon`) |

### Paginación y filtros

Todos los listados CRUD aceptan `page` (base 0) y `size` (por defecto 20; se acota al rango 1 a 100). Cuando se envía `page`, el cuerpo sigue siendo un arreglo JSON con la porción pedida, ordenado por la clave primaria, y el encabezado `X-Total-Count` informa el total de registros que cumplen los filtros. Sin `page` se devuelve la lista completa, como antes. Si `page` supera la última página, la respuesta es `[]` con el total correcto. En paquetes y rutas, la visibilidad por rol se aplica antes de paginar y contar.

| Recurso | Filtros opcionales (además de `page` y `size`) |
|---|---|
| `/paquete` | `estado`, `centroId`, `q` (contiene, en código o dirección de destino) |
| `/usuarios` | `rol`, `q` (contiene, en nombre o correo) |
| `/ruta` | `centroId`, `repartidorId` |
| `/vehiculos` | `centroId`, `q` (contiene, en patente) |
| `/repartidor` | `centroId`, `usuarioId` |
| `/rutapaquete` | `rutaId`, `paqueteId`, `resultado` (`Pendiente`, `Entregado`, `Fallido`) |
| `/eventoseguimiento` | `paqueteId`, `estado` |
| `/auditoria` | `paqueteId`, `usuarioId` |
| `/centrodistribucion` | `ciudad` (contiene), `q` (contiene, en nombre) |

Un valor no válido en `rol`, `estado` o `resultado` responde 400. El frontend (navegador) puede leer `X-Total-Count` porque el backend lo expone por CORS.

```bash
curl -si "http://localhost:8080/api/paquete?estado=Registrado&page=0&size=2" -H "Authorization: Bearer $TOKEN"
# HTTP/1.1 200
# X-Total-Count: 3
# [ ...dos paquetes... ]
```

En PowerShell, `curl.exe -si "http://localhost:8080/api/paquete?page=0&size=2" -H "Authorization: Bearer $token"` (las comillas evitan que `&` se interprete como operador).

### Ejemplos

Las respuestas siguientes provienen de una ejecución real con los datos de `createDatabase.sql`; los identificadores y códigos varían. Se asume `TOKEN` obtenido como en el paso 8. Cada ejemplo indica el usuario que debe autenticarse.

**Registrarse como cliente** (sin token). La contraseña debe tener entre 8 y 128 caracteres. El rol no se puede enviar: siempre es `cliente`.

```bash
curl -s -X POST http://localhost:8080/api/auth/registro \
  -H "Content-Type: application/json" \
  -d '{"nombre":"Ana Pérez","email":"ana.perez@example.cl","password":"claveSegura1"}'
```

```json
{"usuarioId":6,"nombre":"Ana Pérez","email":"ana.perez@example.cl","rol":"cliente","keycloakId":"7a42f4aa-15c8-47da-ac90-61cdd5e1a617"}
```

Estado 201. Con ese correo y contraseña se puede obtener un token como en el paso 8. Responde 409 `{"error":"El correo ya está registrado"}` si el correo ya existe (en Keycloak o en la base) y 400 si el nombre está vacío, el correo no es válido o la contraseña tiene menos de 8 caracteres. Si no se puede crear el perfil en la base, la cuenta de Keycloak recién creada se elimina. Si Keycloak no está disponible responde 503.

**Crear una cuenta del personal** (`despachador@grupo5.cl`). En la aplicación web, «Usuarios» → «Crear usuario» pide nombre, correo, rol y «Contraseña temporal» (mínimo 8 caracteres). El backend crea la cuenta en Keycloak (habilitada, con el rol elegido y esa contraseña como **temporal**) y luego el perfil en la base; no hay que copiar ningún identificador. La persona ingresa con su correo y la contraseña temporal, y Keycloak le exige cambiarla en el primer inicio de sesión por la web. Mientras no la cambie, un `grant_type=password` directo (como el del paso 8) responde `Account is not fully set up`. Si el rol es `repartidor`, la aplicación recuerda que además debe crearse su ficha en «Repartidores» (centro de distribución).

```bash
curl -s -X POST http://localhost:8080/api/usuarios \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"nombre":"Luis Soto","email":"luis.soto@example.cl","rol":"repartidor","password":"temporal123"}'
```

```json
{"usuarioId":7,"nombre":"Luis Soto","email":"luis.soto@example.cl","rol":"repartidor","keycloakId":"0d98447c-9149-41e3-99f5-895e60fd7b54"}
```

Estado 201. El cuerpo admite dos variantes, y debe enviarse **exactamente una** de `password` o `keycloakId`; si no, responde 400:

- Cuenta nueva: `{"nombre","email","rol","password"}` (como arriba). El correo se normaliza a minúsculas y se usa también como nombre de usuario.
- Vincular una cuenta que ya existe en Keycloak: `{"nombre":"Luis Soto","email":"luis.soto@example.cl","rol":"repartidor","keycloakId":"<sub de la cuenta>"}`. No modifica Keycloak.

Respuestas: 400 si falta o sobra `password`/`keycloakId`, el rol no es `cliente`, `repartidor` o `despachador`, o la contraseña tiene menos de 8 caracteres; 409 si el correo ya existe (en la base o en Keycloak); 503 si Keycloak no está disponible. Si falla la inserción en la base, la cuenta de Keycloak recién creada se elimina.

`PUT /api/usuarios/{id}` mantiene la cuenta al día: si cambian el nombre o el correo, se actualiza el usuario de Keycloak (el correo es también el nombre de usuario); si cambia el rol, se reemplaza el rol de realm (se quita el anterior y se agrega el nuevo). Primero se modifica Keycloak y después la base; si la base falla, se revierte Keycloak. `keycloakId` no se puede modificar. `DELETE /api/usuarios/{id}` elimina el perfil y después la cuenta de Keycloak; si este último paso falla, el servidor lo registra como advertencia y igualmente responde 204. Si el usuario tiene registros asociados, el borrado responde 409 y no toca Keycloak. Por seguridad, un despachador no puede eliminar su propia cuenta ni cambiar su propio rol (409).

**Registrar un paquete**: ver [Funcionalidades del Laboratorio 2](#funcionalidades-del-laboratorio-2).

**Asignar una ruta** (`despachador@grupo5.cl`). `fecha` es opcional (por defecto, ahora). La operación es atómica: si falla la capacidad del vehículo o un paquete no está asignable, no se crea nada.

```bash
curl -s -X POST http://localhost:8080/api/ruta/asignar \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"centroDistId":1,"repartidorId":1,"vehiculoId":1,"paqueteIds":[6]}'
```

```json
{"rutaId":6,"centroDistId":1,"repartidorId":1,"vehiculoId":1,"fecha":"2026-10-31T17:59:36.572791"}
```

Estado 201. Los paquetes pasan a `En reparto`.

**Cambiar la dirección de destino** (`cliente1@grupo5.cl`, dueño del paquete). Genera un registro en la auditoría:

```bash
curl -s -X PATCH http://localhost:8080/api/paquete/6/direccion \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"direccionDestino":"Av. Apoquindo 4500, Las Condes"}'
```

Devuelve el paquete actualizado (estado 200). Si el paquete está `Entregado` o `Devuelto a origen`, responde 409 `{"error":"No se puede cambiar el destino de un paquete en estado final"}`.

**Entrega fallida** (`repartidor1@grupo5.cl`, repartidor de la ruta). Incrementa los intentos y reprograma el paquete; al superar 3 intentos lo devuelve a origen y crea el paquete de retorno:

```bash
curl -s -X POST http://localhost:8080/api/paquete/6/entrega-fallida \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"rutaId":6,"motivo":"Cliente ausente"}'
```

```json
{"paqueteId":6,"usuarioClienteId":4,"centroDistId":1,"paqueteOrigenId":null,"codigo":"G5-6a43783816fa4e8dbc5cd6b1091cd166","estado":"Reprogramado","peso":2.50,"volumen":0.40,"direccionDestino":"Av. Apoquindo 4500, Las Condes","intentos":1,"fechaCompromiso":"2026-11-10T18:00:00","despachadoAt":"2026-10-31T17:59:36.574904","entregadoAt":null,"fechaReprogramada":"2026-11-01T17:59:44.6196"}
```

**Seguimiento por código** (cualquier usuario autenticado con acceso al paquete):

```bash
curl -s http://localhost:8080/api/tracking/G5-6a43783816fa4e8dbc5cd6b1091cd166 -H "Authorization: Bearer $TOKEN"
```

```json
{"codigo":"G5-6a43783816fa4e8dbc5cd6b1091cd166","estado":"Reprogramado","direccionDestino":"Av. Apoquindo 4500, Las Condes","fechaCompromiso":"2026-11-10T18:00:00","entregadoAt":null,"intentos":1,"fechaReprogramada":"2026-11-01T17:59:44.6196","eventos":[{"estado":"Registrado","descripcion":"Paquete registrado","fecha":"2026-10-31T17:59:29.40388"},{"estado":"En reparto","descripcion":"Asignado a la ruta 6","fecha":"2026-10-31T17:59:36.585113"},{"estado":"Reprogramado","descripcion":"Intento fallido 1 (Cliente ausente); reprogramado","fecha":"2026-10-31T17:59:44.633192"}]}
```

**Refrescar la vista materializada** (`despachador@grupo5.cl`):

```bash
curl -s -X POST http://localhost:8080/api/reportes/refrescar -H "Authorization: Bearer $TOKEN"
```

```json
{"refrescadoEn":"2026-10-31T17:59:44"}
```

**Alertas de desempeño** (`despachador@grupo5.cl`). Lista los repartidores y centros cuyo porcentaje de entregas a tiempo (`pctATiempo`) está bajo el umbral (por defecto 85):

```bash
curl -s "http://localhost:8080/api/reportes/alertas?umbral=85" -H "Authorization: Bearer $TOKEN"
```

```json
{"umbral":85,"repartidores":[{"centroId":1,"centroNombre":"CD Santiago G5","repartidorId":2,"repartidorNombre":"repartidor2","entregasTotales":2,"entregasATiempo":1,"intentosTotales":2,"paquetesAtendidos":2,"pctATiempo":50.00,"intentosPromedio":1.00},{"centroId":1,"centroNombre":"CD Santiago G5","repartidorId":1,"repartidorNombre":"repartidor1","entregasTotales":3,"entregasATiempo":2,"intentosTotales":4,"paquetesAtendidos":4,"pctATiempo":66.67,"intentosPromedio":1.00}],"centros":[{"centroId":1,"centroNombre":"CD Santiago G5","entregasTotales":5,"entregasATiempo":3,"pctATiempo":60.00,"intentosPromedio":1.00}]}
```

**Mapa base** (cualquier rol autenticado). Devuelven GeoJSON (RFC 7946) con `Content-Type: application/geo+json` y coordenadas `[lng, lat]`. Sin token responden 401 `{"error":"No autenticado"}`. Los centros sin `ubicacion` o sin `cobertura` se omiten.

```bash
curl -s http://localhost:8080/api/mapa/centros -H "Authorization: Bearer $TOKEN"
```

```json
{"type":"FeatureCollection","features":[
  {"type":"Feature","geometry":{"type":"Point","coordinates":[-70.65,-33.445]},
   "properties":{"id":1,"tipo":"centro","ciudad":"Santiago","nombre":"CD Santiago G5"}},
  {"type":"Feature","geometry":{"type":"MultiPolygon","coordinates":[[[[-70.7,-33.44],[-70.69,-33.405],"..."]]]},
   "properties":{"tipo":"cobertura","nombre":"CD Santiago G5","centroId":1}}
]}
```

La respuesta real trae 6 features con los datos de demostración (3 centros y 3 coberturas), en la forma de los dos ejemplos anteriores.

```bash
curl -s http://localhost:8080/api/mapa/comunas -H "Authorization: Bearer $TOKEN"
```

```json
{"type":"FeatureCollection","features":[
  {"type":"Feature","geometry":{"type":"MultiPolygon","coordinates":[[[[-70.679454,-33.446017],[-70.679089,-33.448368],"..."]]]},
   "properties":{"id":6,"nombre":"Estación Central"}}
]}
```

La respuesta real trae 35 features ordenados por nombre. En PowerShell, `Invoke-RestMethod` ya devuelve el objeto: `(Invoke-RestMethod http://localhost:8080/api/mapa/centros -Headers @{ Authorization = "Bearer $token" }).features.Count`.

### Errores

Todos los errores tienen la forma `{"error": "mensaje"}`.

| Estado | Causa | Ejemplo |
|---|---|---|
| 400 | Datos inválidos o faltantes | `{"error":"fechaCompromiso: no debe ser nulo; direccionDestino: no debe estar vacío; ..."}` |
| 401 | Token ausente, inválido, expirado, sin perfil local o con rol distinto al del perfil | `{"error":"No autenticado"}` |
| 403 | El rol no tiene permiso, o el recurso pertenece a otro usuario | `{"error":"No tiene permiso para esta operación"}` |
| 404 | Recurso inexistente | `{"error":"Paquete inexistente"}` |
| 409 | Conflicto con una regla de negocio (capacidad, estado, restricción de la base) | `{"error":"No se puede cambiar el destino de un paquete en estado final"}` |
| 500 | Error interno no clasificado | `{"error":"Error interno"}` |
| 503 | Keycloak no disponible al registrar una cuenta | `{"error":"Servicio de identidad no disponible"}` |

## Objetos de base de datos

| Requisito | Objeto | Archivo |
|---|---|---|
| Procedimiento 1: asignar paquetes a una ruta de forma atómica | `asignar_ruta(centro, repartidor, vehiculo, fecha, paquetes[], INOUT ruta_id)` | `database/03-storedProced.sql` |
| Procedimiento 2: entrega fallida, reintentos y retorno a origen | `registrar_entrega_fallida(paquete, ruta, motivo)` | `database/03-storedProced.sql` |
| Apoyo: entrega exitosa y gestión de paquetes en rutas | `registrar_entrega_exitosa`, `agregar_paquete_ruta`, `quitar_paquete_ruta` | `database/03-storedProced.sql` |
| Trigger 1: capacidad de peso y volumen del vehículo | `check_route_capacity()` con trigger `route_capacity_before_insert` (sobre `ruta_paquete`) | `database/04-triggers.sql` |
| Trigger 2: auditoría de cambios de destino (y bloqueo en estados finales) | `audit_destination_change()` con trigger `destination_audit_before_update` (sobre `paquete`) | `database/04-triggers.sql` |
| Auditoría inmutable | `proteger_auditoria()` con trigger `auditoria_inmutable` (bloquea UPDATE y DELETE) | `database/04-triggers.sql` |
| Integridad adicional | Triggers `perfil_repartidor`, `perfil_usuario`, `proteger_ciclo`, `coherencia_ruta`, `capacidad_modificada`, `coherencia_asignacion` | `database/04-triggers.sql` |
| Vista materializada de rendimiento | `mv_rendimiento_entregas` (índice único `idx_mv_rendimiento_centro_repartidor`) y función `refrescar_mv_rendimiento()` (`REFRESH ... CONCURRENTLY`) | `database/02-materialViews.sql` |
| Refresco programado | `@Scheduled` diario a las 03:00 (`America/Santiago`) en `ReporteService`; se cambia con `REFRESH_CRON` | `backend/.../services/ReporteService.java` |
| Lab 2: alta de envío con centro por cobertura | `crear_envio` | `database/07-lab2.sql` |
| Lab 2: bloqueo de entrega a más de 100 m | `validar_entrega_gps()` (trigger sobre `paquete`) | `database/07-lab2.sql` |
| Lab 2: rutas equilibradas | `planificar_rutas` (`ST_ClusterKMeans`) | `database/07-lab2.sql` |
| Lab 2: entregas fallidas por comuna | `mv_entregas_fallidas_comuna` | `database/07-lab2.sql` |
| Índices | `idx_paquete_codigo` (HASH), `idx_paquete_estado`, `idx_evento_seguimiento_paquete_fecha`, `uq_ruta_paquete_pendiente` | `database/01-dbCreate.sql` |

## Pruebas

Pruebas unitarias del backend, incluido el validador GeoJSON y el rechazo 401 de `/api/mapa/*` (no requieren base de datos ni Keycloak):

```bash
cd backend
./mvnw test
```

Pruebas SQL (reglas de negocio de Lab 1 y aserciones espaciales de Lab 2): ver el paso 3. Son de solo lectura o terminan en `ROLLBACK`.

Pruebas de integración HTTP (`backend/tests/verify_api.py`). Usan Python 3 sin dependencias, tokens reales de Keycloak y crean datos: úselas solo con una base recién instalada (`docker compose down -v && docker compose up -d`), con Keycloak y el backend en ejecución:

```bash
cd backend/tests
python3 verify_api.py
# variables opcionales: API_URL (por defecto http://localhost:8080)
#                       KEYCLOAK_ISSUER (por defecto http://localhost:8081/realms/logistica-g5)
#                       KEYCLOAK_ADMIN_CLIENT_SECRET (por defecto el secreto de desarrollo de logistica-admin)
```

Incluyen la paginación y los filtros de todos los listados y el registro de clientes (la cuenta de prueba se elimina al terminar).

Resultado esperado: `Integración HTTP aprobada: 185 respuestas verificadas; JWT reales, RBAC, CRUD y procedimientos.`

Pruebas HTTP de las cinco funcionalidades del Lab 2 (también sobre una base recién instalada):

```bash
python3 backend/tests/verify_lab2.py
```

Resultado esperado: `Pruebas HTTP del Lab 2 aprobadas`.

Pruebas de concurrencia (`backend/tests/concurrencia.py`): una edición del paquete simultánea con su entrega, y dos asignaciones simultáneas a una ruta con capacidad para una sola. Requieren `psql` en el `PATH` (o `PSQL_BIN`), Keycloak y el backend en ejecución, y crean datos, por lo que deben usarse solo en una base de pruebas:

```bash
cd backend/tests
DB_NAME=logistica_g5 DB_PASSWORD=logistica python3 concurrencia.py
# variables opcionales: DB_HOST, DB_PORT, DB_USER, API_URL, KEYCLOAK_ISSUER
```

Resultado esperado: `Concurrencia aprobada: PUT conserva la entrega confirmada y la ruta no excede su capacidad.`
