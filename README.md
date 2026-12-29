# Nexo · Plataforma de Logística y Seguimiento de Envíos

Laboratorio 2 de Taller de Base de Datos 2-2026, USACH. **Grupo 5.**

Sistema para gestionar centros de distribución, paquetes, vehículos, repartidores, rutas y eventos de seguimiento, con datos geoespaciales en PostGIS.

## Arquitectura y tecnologías

```text
React + Leaflet  ──HTTP/JSON y GeoJSON──>  API Spring Boot  ──SQL (JdbcTemplate)──>  PostgreSQL + PostGIS
      │                                          │
      └────────── OAuth2 + PKCE ──> Keycloak ────┘  (la API valida el JWT)
```

| Capa | Tecnología |
| --- | --- |
| Base de datos | PostgreSQL 17 + PostGIS 3.5, índices GiST en cada columna espacial |
| Backend | Java 25, Spring Boot 4.2.1, `JdbcTemplate` sin ORM, capas controller / service / repository |
| Seguridad | JWT emitido por Keycloak 26, RBAC con los roles `cliente`, `repartidor` y `despachador` |
| Frontend | React 19, Vite, Leaflet con teselas de OpenStreetMap |

```text
compose.yaml   PostGIS y Keycloak
database/      Scripts SQL (esquema, procedimientos, comunas, datos de prueba, vista materializada) y sus pruebas
keycloak/      Realm de demostración que se importa al arrancar
backend/       API REST (pruebas HTTP en backend/tests/)
frontend/      Aplicación web
presentacion/  Diapositivas de la defensa
```

## Tareas del enunciado

| Tarea | Implementación |
| --- | --- |
| Asignación automática de centro | Procedimiento `crear_envio` con `ST_Contains` (`database/01-schema.sql`) |
| Prueba de entrega a 100 m | Triggers sobre `ruta_paquete` y `paquete` con `ST_DWithin` sobre `geography` (`database/01-schema.sql`) |
| Optimización de rutas | Procedimiento `planificar_rutas` con `ST_ClusterKMeans` (`database/02-rutas.sql`) |
| Seguimiento en tiempo real | `GET /api/rutas/{id}/seguimiento` (GeoJSON) |
| Entregas fallidas por comuna | Vista materializada `entregas_fallidas_por_comuna` (`database/05-reporte-fallos.sql`) |

---

## Manual de instalación y despliegue

### 1. Requisitos

| Herramienta | Versión | Comprobar |
| --- | --- | --- |
| Git | cualquiera reciente | `git --version` |
| Docker Desktop (o Docker Engine con Compose v2), **abierto** | 24 o superior | `docker compose version` |
| JDK | **25** | `java -version` |
| Node.js y npm | 22.12+ o 24+ | `node -v` |
| Python (solo para las pruebas automáticas) | 3.11+ | `python3 --version` |

No se necesita instalar PostgreSQL, Keycloak ni Maven. Los puertos `55432`, `8081`, `8080` y `5173` deben estar libres. La primera instalación necesita internet (imágenes Docker, dependencias Maven y npm, y el mapa base).

### 2. Base de datos y Keycloak

Desde la raíz del repositorio:

```bash
docker compose -p logistica-lab2-dev up -d --wait
```

La primera vez crea la base `logistica_lab2`, ejecuta los scripts de `database/` en orden (incluidos los datos de prueba) e importa el realm `logistica-lab2`.

En Mac con Apple Silicon la imagen de PostGIS corre emulada (`linux/amd64`); Docker Desktop lo hace automáticamente.

### 3. Backend

En una terminal nueva, desde la raíz. `JAVA_HOME` debe apuntar al JDK 25.

macOS o Linux (si `java -version` ya muestra 25, omite la primera línea):

```bash
export JAVA_HOME=$(/usr/libexec/java_home -v 25)   # macOS; en Linux, la ruta de tu JDK 25
cd backend
./mvnw spring-boot:run
```

Windows (PowerShell), ajustando la ruta de tu JDK:

```powershell
$env:JAVA_HOME = "C:\Program Files\Java\jdk-25"
cd backend
.\mvnw.cmd spring-boot:run
```

La API queda en http://localhost:8080. Comprobación: http://localhost:8080/api/salud responde `{"estado":"OK"}`.

### 4. Frontend

En otra terminal, desde la raíz:

```bash
cd frontend
npm ci
npm run dev
```

Abrir http://localhost:5173 (usar exactamente ese origen).

### 5. Cuentas de prueba

Todas usan la contraseña `Lab2Demo2026!`.

| Usuario | Rol | Qué puede hacer |
| --- | --- | --- |
| `cliente1@lab2.test`, `cliente2@lab2.test` | cliente | Crear envíos marcando el destino y ver los propios |
| `despachador@lab2.test` | despachador | Ver todo, planificar rutas, reporte de fallos |
| `repartidor1@lab2.test` … `repartidor4@lab2.test` | repartidor | Sus rutas: iniciar, enviar GPS, registrar entregas y fallos |

### 6. Recorrido de demostración

1. **cliente1** → *Nuevo envío*: marcar un punto dentro de un polígono y crear. El centro se asigna solo. Un punto fuera de toda cobertura se rechaza.
2. **despachador** → *Rutas* → *Centro Santiago* → *Planificar rutas*: el mapa muestra un color por ruta.
3. **despachador** → *Fallidas*: mapa por comuna; *Recalcular reporte* refresca la vista materializada.
4. **repartidor3** → *Rutas*: elegir la ruta planificada, *Iniciar ruta*, hacer clic sobre una parada del mapa como posición y marcar esa entrega como *Entregado*. Con la posición a más de 100 m, la base la rechaza.

### 7. Pruebas

Las pruebas HTTP modifican datos: ejecutarlas sobre una base recién creada (paso 8) con el backend en marcha.

```bash
python3 backend/tests/verificar_api.py
```

Pruebas SQL (no dejan cambios):

```bash
docker compose -p logistica-lab2-dev exec -T db psql -U logistica -d logistica_lab2 -v ON_ERROR_STOP=1 -f - < database/tests/verificar_reglas.sql
```

```bash
docker compose -p logistica-lab2-dev exec -T db psql -U logistica -d logistica_lab2 -v ON_ERROR_STOP=1 -f - < database/tests/verificar_reporte.sql
```

En PowerShell, `<` no existe: usar `Get-Content -Raw -Encoding UTF8 database/tests/verificar_reglas.sql | docker compose ... -f -`.

Pruebas unitarias: `./mvnw clean verify` dentro de `backend/`.

### 8. Detener o reiniciar desde cero

```bash
docker compose -p logistica-lab2-dev down
```

Para borrar los datos y volver a cargar los scripts:

```bash
docker compose -p logistica-lab2-dev down -v
```

### Variables de entorno (opcionales)

| Variable | Valor por defecto |
| --- | --- |
| `SERVER_PORT` | `8080` |
| `DB_HOST` / `DB_PORT` / `DB_NAME` | `localhost` / `55432` / `logistica_lab2` |
| `DB_USER` / `DB_PASSWORD` | `logistica` / `logistica-dev` |
| `KEYCLOAK_PORT` (Compose) | `8081` |
| `KEYCLOAK_ISSUER` | `http://localhost:8081/realms/logistica-lab2` |
| `KEYCLOAK_AUDIENCE` | `logistica-api` |
| `CORS_ORIGINS` | `http://localhost:5173` |
| `VITE_API_URL` / `VITE_KEYCLOAK_URL` (en `frontend/.env.local`) | `http://localhost:8080/api` / `http://localhost:8081` |

Las credenciales incluidas son solo de demostración.

### Problemas frecuentes

| Síntoma | Solución |
| --- | --- |
| `release version 25 not supported` | `JAVA_HOME` apunta a otro JDK; ver paso 3 |
| `failed to connect to the docker API` | Abrir Docker Desktop y esperar a que termine de arrancar |
| `port is already allocated` | Liberar el puerto o cambiar `DB_PORT` / `KEYCLOAK_PORT` (y las variables del backend) |
| Cambié un script SQL y no se aplica | `docker compose -p logistica-lab2-dev down -v` y volver a levantar |

---

## Documentación de la API

Base: `http://localhost:8080`. Salvo `/api/salud`, todo requiere `Authorization: Bearer <token>`.

Obtener un token (cliente `logistica-cli`, solo para pruebas locales):

```bash
curl -s http://localhost:8081/realms/logistica-lab2/protocol/openid-connect/token \
  -d grant_type=password -d client_id=logistica-cli \
  -d username=despachador@lab2.test -d 'password=Lab2Demo2026!'
```

| Método y ruta | Rol | Resultado |
| --- | --- | --- |
| `GET /api/salud` | público | Estado del backend |
| `GET /api/perfil` | autenticado | Perfil y rol |
| `GET /api/centros` · `GET /api/centros/mapa` | autenticado | Centros; GeoJSON con puntos y coberturas |
| `POST /api/paquetes` | cliente, despachador | Crea el envío y asigna centro (201) |
| `GET /api/paquetes?pagina=0&tamano=50` | según identidad | Envíos visibles (máximo 100 por página) |
| `GET /api/paquetes/{id}` · `/eventos` | según identidad | Envío e historial |
| `POST /api/centros/{id}/rutas` | despachador | Planifica rutas por clústeres (201, GeoJSON) |
| `GET /api/rutas` | despachador, repartidor (propias) | Rutas visibles |
| `POST /api/rutas/{id}/iniciar` | despachador, repartidor asignado | Pasa la ruta y sus paquetes a `En reparto` |
| `POST /api/rutas/{id}/posiciones` | repartidor asignado | Registra la posición GPS (201) |
| `POST /api/rutas/{rutaId}/paquetes/{paqueteId}/intentos` | repartidor asignado | Entrega o fallo, validado con GPS (201) |
| `GET /api/rutas/{id}/seguimiento` | despachador, repartidor asignado | GeoJSON de ruta, vehículo y entregas pendientes |
| `GET /api/reportes/entregas-fallidas` | despachador | GeoJSON de fallos por comuna |
| `POST /api/reportes/entregas-fallidas/actualizar` | despachador | Refresca la vista y la devuelve |

Las geometrías usan orden **[longitud, latitud]** en WGS84 (SRID 4326). Las distancias se calculan sobre `geography`, en metros. Las fechas van en ISO 8601 con zona horaria.

Errores: `400` datos inválidos, `401` sin token válido, `403` rol no autorizado, `404` recurso inexistente o ajeno, `409` conflicto de estado o sin recursos para planificar, `422` sin cobertura o prueba de entrega inválida.

### Crear un envío

`POST /api/paquetes` (el despachador además envía `clienteId`):

```json
{
  "direccionDestino": "Av. de prueba 123, Santiago",
  "destino": {"type": "Point", "coordinates": [-70.66, -33.451]},
  "peso": 2.5,
  "volumen": 0.3,
  "fechaCompromiso": "2027-03-15T14:00:00-03:00"
}
```

Respuesta `201`:

```json
{
  "id": 16,
  "codigo": "G5-ea276ee470b04cbda7d162f11f08b3f5",
  "estado": "Registrado",
  "peso": 2.50,
  "volumen": 0.30,
  "direccionDestino": "Av. de prueba 123, Santiago",
  "destino": {"type": "Point", "coordinates": [-70.66, -33.451]},
  "fechaCompromiso": "2027-03-15T17:00:00Z",
  "clienteId": 4,
  "centroId": 1
}
```

### Planificar rutas

`POST /api/centros/1/rutas`, sin cuerpo. Respuesta `201` (recortada):

```json
{
  "type": "FeatureCollection",
  "sinAsignar": 0,
  "features": [
    {"type": "Feature",
     "geometry": {"type": "LineString", "coordinates": [[-70.665, -33.445], [-70.655, -33.448]]},
     "properties": {"tipo": "ruta", "rutaId": 4, "vehiculoId": 3, "patente": "DEMO-03",
                    "repartidor": "Repartidor Tres", "paquetes": 6, "pesoKg": 12.00,
                    "longitudMetros": 13250.41}},
    {"type": "Feature",
     "geometry": {"type": "Point", "coordinates": [-70.655, -33.448]},
     "properties": {"tipo": "entrega", "rutaId": 4, "orden": 1, "paqueteId": 8, "codigo": "G5-..."}}
  ]
}
```

`sinAsignar` cuenta los paquetes que no caben (peso o volumen) en los vehículos libres.

### Enviar posición y consultar seguimiento

`POST /api/rutas/1/posiciones`:

```json
{"type": "Point", "coordinates": [-70.664, -33.447]}
```

`GET /api/rutas/1/seguimiento` devuelve una `FeatureCollection` con Features identificadas por `properties.tipo`:

- `ruta`: LineString planificada.
- `restante`: LineString desde la última posición por las paradas pendientes.
- `vehiculo`: última posición registrada.
- `entrega`: cada paquete pendiente, con `distanciaMetros` (línea recta) y `distanciaRecorridoMetros` (acumulada en orden de visita). Son `null` sin posición GPS.

### Registrar un intento de entrega

`POST /api/rutas/1/paquetes/1/intentos`:

```json
{"resultado": "Fallido", "posicion": {"type": "Point", "coordinates": [-70.66, -33.451]}, "motivo": "Sin moradores"}
```

`resultado` es `Entregado` o `Fallido`; `motivo` solo se envía en los fallos. Una entrega a más de 100 m responde `422`:

```json
{"status": 422, "title": "Unprocessable Content", "detail": "La ubicación GPS supera los 100 metros permitidos respecto al destino"}
```

---

## Decisiones de diseño

- **SRID 4326 y `geography`.** Las columnas son `geometry(..., 4326)`, que es lo que entienden GPS y GeoJSON; toda distancia en metros se calcula convirtiendo a `geography`.
- **Coberturas superpuestas.** Gana el centro más cercano al destino. La frontera del polígono queda fuera (`ST_Contains`).
- **Equilibrio de rutas.** `ST_ClusterKMeans` no garantiza grupos del mismo tamaño: cada paquete toma la zona más cercana que aún tenga cupo (`ceil(n / k)`) y capacidad. Las paradas se ordenan por vecino más cercano desde el centro.
- **Distancias de seguimiento.** Son geodésicas en línea recta entre paradas, no sobre la red de calles.
- **Reporte.** Cada intento fallido se ubica por el GPS del intento. Los límites comunales corresponden a la provincia de Santiago, simplificados a unos 30 m.
