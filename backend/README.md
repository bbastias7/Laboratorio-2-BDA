# Laboratorio 2 BDA - Grupo 5 | Backend

Avance de la plataforma de logística y seguimiento de envíos. La API utiliza Spring Boot 4.2.1, Java 25, Maven, Spring Security OAuth2 Resource Server, Keycloak y PostgreSQL 17 con PostGIS. El acceso a datos se realiza mediante `JdbcTemplate` y SQL parametrizado.

## Alcance del avance

El enunciado del 2-2026 exige API REST multicapa, esquema relacional con PostgreSQL/PostGIS, índices GiST, GeoJSON, seguridad JWT y RBAC, procedimientos almacenados, triggers, vistas materializadas y datos de prueba. La entrega grupal incluye frontend funcional, script SQL completo, README de instalación y consumo de API y presentación PDF/PPTX. El despliegue reproducible es criterio crítico de evaluación.

| Requisito del Grupo 5 | Estado de este avance |
| --- | --- |
| Componente espacial (ubicaciones POINT, recorridos LINESTRING y cobertura POLYGON) | Implementado en el esquema de integración y los endpoints de mapas. GiST en cada columna espacial. |
| Asignación automática de centro al crear un envío (`ST_Contains`) | Implementada mediante `CALL crear_envio(...)`, con registro inicial del evento y rechazo de destinos sin cobertura. |
| Prueba de entrega a máximo 100 metros del destino | Implementada con triggers SQL (`ST_DWithin` sobre `geography`) y endpoint transaccional para registrar entregas y fallos con GPS. |
| Asignación y optimización de rutas | Pendiente. Agrupar los paquetes pendientes de un centro en clústeres geográficos para formar rutas equilibradas por vehículo. El enunciado propone `ST_ClusterKMeans` como ejemplo. |
| Seguimiento desde la última posición del vehículo | Implementado para rutas existentes. La API registra posiciones, calcula distancias geodésicas a paquetes pendientes y devuelve la ruta en GeoJSON. |
| Mapa de entregas fallidas por sector | Vista materializada y consulta GeoJSON para el despachador implementadas con comunas ficticias. Falta la visualización web. |

El esquema relaciona centros, vehículos, repartidores, rutas, paquetes y eventos. Los datos de prueba ya traen dos rutas asignadas. Los envíos nuevos quedan en estado `Registrado` hasta que se implemente la planificación. Para la entrega falta planificar las rutas, integrar el frontend y el SQL definitivo, documentar el arranque en el README principal y preparar la presentación.

## Estructura

```text
backend/
  src/main/java/com/lab2/backend/
    config/         Validación JWT, identidad y errores HTTP
    controllers/    API REST y permisos por operación
    services/       Reglas y transacciones de negocio
    repositories/   SQL parametrizado, llamadas a procedimientos y PostGIS
    model/          Modelos de lectura y persistencia
    dto/            Validación y formato GeoJSON de entrada
  src/main/resources/application.properties
  dev/              Entorno de integración (SQL, Keycloak, Docker y pruebas HTTP)
```

## Arranque local de este avance

Requisitos: JDK 25, Docker Desktop o Docker Engine con Compose y acceso inicial a las dependencias Maven. Python 3 es necesario solamente para la prueba HTTP automatizada. Ejecutar los siguientes comandos desde `backend/`.

1. Confirmar que `JAVA_HOME` apunta al JDK 25 y que `java -version` corresponde a esa versión. En IntelliJ, abrir `backend/pom.xml` como proyecto Maven y seleccionar JDK 25 como SDK del proyecto y del ejecutor Maven.

   En PowerShell se puede seleccionar el JDK solo para esta consola. Ajustar la primera línea a la ubicación del JDK instalado.

   ```powershell
   $env:JAVA_HOME = "$env:USERPROFILE\.jdks\corretto-25.0.5"
   $env:Path = "$env:JAVA_HOME\bin;$env:Path"
   .\mvnw.cmd -version
   ```

2. Levantar la base PostGIS y Keycloak con los datos sintéticos ya incluidos. El comando espera hasta que PostgreSQL responde por TCP con PostGIS y usuarios cargados, y el realm de Keycloak responde por HTTP.

   ```powershell
   docker compose -p logistica-lab2-dev -f dev/compose.yaml up -d --wait
   ```

   PostgreSQL escucha en `localhost:55432`, base `logistica_lab2`, usuario `logistica`. Keycloak escucha en `http://localhost:8081` con el realm `logistica-lab2`. El esquema y sus datos se cargan cuando se crea por primera vez el volumen de desarrollo. Para actualizar un volumen anterior con soporte de intentos, seguir las [instrucciones del reporte](#reporte-de-entregas-fallidas-por-comuna). Si ya existe una base del equipo, ajustar las variables y coordinar la integración del esquema antes de usar este entorno.

3. Compilar y ejecutar las pruebas Maven.

   ```powershell
   .\mvnw.cmd clean verify
   ```

4. Iniciar la aplicación.

   ```powershell
   .\mvnw.cmd spring-boot:run
   ```

   También se puede ejecutar `BackendApplication` desde IntelliJ IDEA o `java -jar target/backend-0.0.1-SNAPSHOT.jar`. En Linux/macOS usar `./mvnw` para los comandos Maven (si fuese necesario, aplicar `chmod +x mvnw`).

5. En otra consola, verificar que la API inició.

   ```powershell
   Invoke-RestMethod http://localhost:8080/api/salud
   python dev/verificar_api.py
   ```

   Las pruebas HTTP usan únicamente los datos sintéticos del entorno `dev/` y crean nuevos paquetes y posiciones GPS. Pueden repetirse sobre el mismo entorno de integración. El endpoint de salud comprueba que la API responde. La prueba HTTP verifica las dependencias externas y el caso funcional completo.

6. Detener el backend con `Ctrl+C` y luego los contenedores del entorno.

   ```powershell
   docker compose -p logistica-lab2-dev -f dev/compose.yaml down
   ```

### Variables configurables

| Variable | Valor de desarrollo |
| --- | --- |
| `SERVER_PORT` | `8080` |
| `DB_HOST` | `localhost` |
| `DB_PORT` | `55432` |
| `DB_NAME` | `logistica_lab2` |
| `DB_USER` | `logistica` |
| `DB_PASSWORD` | `logistica-dev` |
| `KEYCLOAK_ISSUER` | `http://localhost:8081/realms/logistica-lab2` |
| `KEYCLOAK_AUDIENCE` | `logistica-api` |
| `CORS_ORIGINS` | `http://localhost:5173` (lista separada por comas) |

Si el puerto de Keycloak cambia en Compose (`KEYCLOAK_PORT`), actualizar también `KEYCLOAK_ISSUER`. Las credenciales incluidas son exclusivamente de demostración. El entorno final debe configurar sus propias credenciales, HTTPS y orígenes autorizados.

## Autenticación y roles

Keycloak emite los JWT. La API verifica su firma, emisor, vencimiento y audiencia `logistica-api`, vincula `sub` con `usuario.keycloak_id` y exige coincidencia del rol del token con el perfil SQL. El cliente ve sus propios envíos. El repartidor puede consultar el detalle y los eventos de los paquetes pendientes en sus rutas planificadas o en reparto. El acceso a esos datos termina al cerrar el intento o la ruta. El despachador puede consultar todos los paquetes y rutas.

El frontend debe utilizar el cliente público `logistica-web`, con Authorization Code + PKCE y origen `http://localhost:5173`. Para pruebas locales de consola existe `logistica-cli` con Direct Access Grants, únicamente para las cuentas sintéticas.

| Usuario de prueba | Rol |
| --- | --- |
| `cliente1@lab2.test` / `cliente2@lab2.test` | cliente |
| `repartidor1@lab2.test` / `repartidor2@lab2.test` | repartidor |
| `despachador@lab2.test` | despachador |

Contraseña de prueba para todas estas cuentas: `Lab2Demo2026!`.

Ejemplo de obtención de JWT y consulta en PowerShell:

```powershell
$jwt = (Invoke-RestMethod -Method Post `
  -Uri 'http://localhost:8081/realms/logistica-lab2/protocol/openid-connect/token' `
  -ContentType 'application/x-www-form-urlencoded' `
  -Body @{grant_type='password'; client_id='logistica-cli'; username='cliente1@lab2.test'; password='Lab2Demo2026!'}).access_token
$headers = @{Authorization="Bearer $jwt"}
Invoke-RestMethod -Uri 'http://localhost:8080/api/perfil' -Headers $headers
```

## Contrato REST

| Método y ruta | Rol / alcance | Resultado |
| --- | --- | --- |
| `GET /api/salud` | Público | Estado HTTP del backend |
| `GET /api/perfil` | Autenticado | Perfil local y rol |
| `GET /api/centros` | Autenticado | Centros, direcciones y puntos |
| `GET /api/centros/mapa` | Autenticado | FeatureCollection de centros y coberturas |
| `POST /api/paquetes` | Cliente (propio), despachador (cualquier cliente) | Envío con centro asignado, 201 |
| `GET /api/paquetes?pagina=0&tamano=50` | Según identidad | Lista paginada, máximo 100 por consulta |
| `GET /api/paquetes/{id}` | Según identidad | Envío visible |
| `GET /api/paquetes/{id}/eventos` | Según identidad | Historial cronológico del envío |
| `GET /api/rutas` | Despachador, repartidor (propias) | Rutas visibles |
| `POST /api/rutas/{id}/posiciones` | Repartidor asignado a ruta en reparto | Posición GPS registrada, 201 |
| `POST /api/rutas/{rutaId}/paquetes/{paqueteId}/intentos` | Repartidor asignado a ruta en reparto | Intento de entrega o fallo validado con GPS, 201 |
| `GET /api/rutas/{id}/seguimiento` | Despachador, repartidor asignado | FeatureCollection de seguimiento |
| `GET /api/reportes/entregas-fallidas` | Despachador | GeoJSON con el último recuento de fallos por comuna |

Todas las coordenadas GeoJSON usan orden **[longitud, latitud]** y WGS84 (SRID 4326). Las distancias usan `geography`, en metros. Los tiempos se intercambian en ISO 8601 con zona horaria. La API devuelve `401` ante ausencia o invalidez del token, `403` ante un rol sin autorización, `404` para un recurso inexistente o ajeno, `409` ante conflictos de estado y `422` cuando no hay cobertura o el cliente es inválido. La información de errores SQL queda en los registros del servidor.

### Registrar un envío

El cuerpo de `POST /api/paquetes` es JSON. Cuando el actor es cliente, su ID se obtiene de la sesión. El despachador debe incluir `clienteId`. El centro se determina en SQL. Usar una fecha de compromiso futura.

```json
{
  "direccionDestino": "Av. de prueba, Santiago",
  "destino": {"type": "Point", "coordinates": [-70.66, -33.451]},
  "peso": 2.5,
  "volumen": 0.3,
  "fechaCompromiso": "2027-01-15T14:00:00-03:00"
}
```

Respuesta ilustrativa, 201 Created (la fecha de respuesta puede normalizarse a UTC):

```json
{
  "id": 4,
  "codigo": "G5-ea276ee470b04cbda7d162f11f08b3f5",
  "estado": "Registrado",
  "peso": 2.50,
  "volumen": 0.30,
  "direccionDestino": "Av. de prueba, Santiago",
  "destino": {"type": "Point", "coordinates": [-70.66, -33.451]},
  "fechaCompromiso": "2027-01-15T17:00:00Z",
  "clienteId": 4,
  "centroId": 1
}
```

### Registrar la posición del vehículo

El repartidor 1 tiene asignada la ruta de prueba activa `1`. Enviar a `POST /api/rutas/1/posiciones`:

```json
{"type": "Point", "coordinates": [-70.664, -33.447]}
```

La posición queda asociada a la ruta, su vehículo y una marca de tiempo del servidor. Para el mapa, utilizar `GET /api/rutas/1/seguimiento`. Su respuesta es un objeto GeoJSON con `Content-Type: application/geo+json` y tres clases de Feature identificadas por `properties.tipo`:

- `ruta`: LineString de la trayectoria registrada en la base.
- `vehiculo`: Point de la última posición registrada para la ruta.
- `entrega`: Point de cada paquete pendiente con `paqueteId`, `codigo` y `distanciaMetros`.

La distancia estima la separación geodésica directa desde el último GPS recibido en esa ruta hasta cada destino. Si aún falta el GPS, se devuelve la trayectoria y los destinos con `distanciaMetros: null`. El frontend puede consultar periódicamente el endpoint para actualizar el mapa. Si falta la trayectoria, se omite esa Feature hasta que el módulo de planificación la genere.

## Contrato de integración con el equipo de base de datos

Los scripts `dev/01-schema.sql`, `dev/02-seed.sql` y `dev/03-reporte-fallos.sql` permiten desarrollar y probar el backend de forma independiente. El equipo SQL debe integrar los nombres y tipos que utiliza la API, o acordar cambios con el equipo backend. La versión final del script de base de datos deberá incluir las reglas pendientes, vistas materializadas y datos completos.

El procedimiento utilizado es `crear_envio(BIGINT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, NUMERIC, NUMERIC, TIMESTAMPTZ, INOUT BIGINT)`. El último parámetro retorna el ID del paquete. Debe insertar el paquete y su evento inicial de forma atómica, seleccionar un centro mediante `ST_Contains` y emitir los estados SQL `P2001` (fuera de cobertura) y `P2002` (cliente inválido). En caso de superposición de coberturas, el esquema de integración elige el centro más próximo con `ST_Distance` sobre `geography`, con desempate por ID. La frontera se excluye conforme a `ST_Contains`.

La estructura de `ruta_paquete` distingue resultados `Pendiente`, `Entregado`, `Fallido`, guarda `posicion_intento` (con índice GiST) y `motivo_fallo`. Los triggers `trg_validar_prueba_entrega_ruta_paquete` y `trg_validar_prueba_entrega_paquete` exigen una posición GPS válida a como máximo 100 m del destino (`ST_DWithin` sobre `geography`), emitiendo `P2003` (sin GPS) o `P2004` (> 100 m) incluso por SQL directo. Se conserva el historial de intentos y existe una asignación pendiente máxima por paquete. Las futuras operaciones de despacho deben coordinar el estado de `paquete`, `ruta`, `ruta_paquete` y sus eventos en una transacción.

## Estado de los módulos del Grupo 5

La planificación de rutas sigue pendiente. El registro de intentos y la consulta del reporte ya están disponibles en la API.

### Planificación y asignación

- **Backend**. Proponer `POST /api/centros/{id}/rutas` para el despachador. Seleccionar paquetes pendientes del centro sin asignación activa, validar vehículos y repartidores disponibles y guardar la asignación, la trayectoria y los eventos de salida. La operación debe permitir iniciar la ruta para habilitar el registro GPS.
- **SQL**. Agrupar por cercanía y acordar cómo medir el equilibrio. Por ejemplo, minimizar diferencias de carga entre vehículos, respetar peso y volumen y devolver los paquetes que quedan sin capacidad. Usar el índice único de asignación pendiente y proteger el proceso ante dos despachos simultáneos.
- **Prueba**. Preparar al menos dos vehículos y dos repartidores disponibles en un mismo centro y varios destinos sin ruta. Comprobar que ningún paquete se repite, que cada vehículo respeta sus límites y que las rutas aparecen en seguimiento. Los datos actuales tienen un vehículo por centro.

### Registro de intentos y prueba de entrega

- **Endpoint**: `POST /api/rutas/{rutaId}/paquetes/{paqueteId}/intentos` (rol `repartidor` asignado a una ruta `En reparto`).
- **Cuerpo JSON**: `resultado` (`Entregado` o `Fallido`), `posicion` (GeoJSON `Point`) y `motivo` (obligatorio solo si `resultado` es `Fallido`).
- **Transacción y SQL**: Bloquea la ruta y la asignación con `FOR UPDATE`, actualiza `ruta_paquete` (disparando la validación de 100 m con `ST_DWithin` sobre `geography`), actualiza el estado del paquete (`Entregado` o `Reprogramado`), registra la posición GPS en `posicion_vehiculo` y guarda el evento en `evento_seguimiento`. Si el GPS supera 100 m (`P2004`) o falta (`P2003`), la API responde `422` y revierte la transacción.

### Reporte de entregas fallidas por comuna

`GET /api/reportes/entregas-fallidas` requiere un token de despachador y devuelve una `FeatureCollection` con tipo `application/geo+json`. Cada comuna aparece como `MultiPolygon` con las propiedades `comunaId`, `nombre` e `intentosFallidos`, incluso cuando el total es cero. Poniente y Oriente son rectángulos ficticios de prueba. Para usar el mapa con datos reales se deben cargar los límites comunales en `comuna` (SRID 4326).

Cada asignación con resultado `Fallido` cuenta una vez según el GPS registrado en `ruta_paquete.posicion_intento`. Los reintentos en otras rutas se suman aunque el paquete se entregue después. En un borde compartido o solapamiento gana el menor ID de comuna. El campo superior `sinComuna` cuenta los fallos sin GPS o fuera de los polígonos. El reporte omite datos personales y posiciones individuales.

**Instalación.** Compose aplica `03-reporte-fallos.sql` automáticamente en bases nuevas. Si el volumen ya tiene el esquema de intentos con `posicion_intento` y aún no tiene el reporte, ejecutar una sola vez desde `backend/` tras levantar Compose.

```powershell
docker compose -p logistica-lab2-dev -f dev/compose.yaml exec -T db psql -U logistica -d logistica_lab2 -v ON_ERROR_STOP=1 -f /docker-entrypoint-initdb.d/03-reporte-fallos.sql
```

**Actualización manual.** Tras registrar fallos o cambiar los límites, el responsable de la base debe refrescar la vista antes de consultar el mapa. `actualizadoEn` indica el inicio del último refresco o de la creación inicial. Leer el reporte no lo recalcula. Para la consulta usar un JWT obtenido con `despachador@lab2.test`.

```powershell
docker compose -p logistica-lab2-dev -f dev/compose.yaml exec -T db psql -U logistica -d logistica_lab2 -v ON_ERROR_STOP=1 -c "REFRESH MATERIALIZED VIEW entregas_fallidas_por_comuna"
Invoke-RestMethod -Uri 'http://localhost:8080/api/reportes/entregas-fallidas' -Headers @{Authorization="Bearer $jwt"; Accept="application/geo+json"}
```

**Prueba SQL.** Con las comunas de demostración, este script comprueba dos fallos en Poniente (uno en el límite), uno en Oriente y otro fuera del mapa. Verifica el total después de entregar el paquete y revierte los datos de prueba.

```powershell
Get-Content -Raw -Encoding UTF8 dev/verificar_reporte.sql | docker compose -p logistica-lab2-dev -f dev/compose.yaml exec -T db psql -U logistica -d logistica_lab2 -v ON_ERROR_STOP=1
```

Se puede avanzar en paralelo usando las rutas de prueba para entregas y fallos sintéticos para el mapa. Para validar la integración completa, crear un envío, asignarlo a una ruta, iniciar el reparto, registrar GPS, consultar el seguimiento, registrar el intento y refrescar el reporte. Los CRUD adicionales y las reglas heredadas del Laboratorio 1 quedan sujetos a los flujos que defina el grupo.
