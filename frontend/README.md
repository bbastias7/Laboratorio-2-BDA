# Nexo · Consulta de envíos

Primera etapa del frontend del Grupo 5. Usa React, Vite, Keycloak JS y Leaflet. Requiere Node.js 22.12+ o 24 y npm.

1. Sigue el [arranque del backend](../backend/README.md) para iniciar PostGIS, Keycloak y la API.
2. En otra terminal, desde `frontend/`, ejecuta `npm ci` y luego `npm run dev`.
3. Abre http://localhost:5173/ e inicia sesión con una cuenta de prueba del README del backend. El cliente público `logistica-web` requiere ese origen exacto.
4. Busca un código o dirección, filtra por estado y selecciona un envío para revisar sus eventos. En Centros comprueba los puntos y polígonos de cobertura. Cierra sesión y repite con otro rol para comprobar la visibilidad.

La API controla los permisos. La búsqueda se realiza en memoria tras leer las páginas visibles. El mapa base necesita conexión con OpenStreetMap. Las geometrías provienen de PostGIS a través de la API.

Para cambiar los servidores, define `VITE_API_URL` (por defecto `http://localhost:8080/api`) y `VITE_KEYCLOAK_URL` (por defecto `http://localhost:8081`) en `.env.local` sin barra final y reinicia Vite. Para compilar ejecuta `npm run build`.

Quedan fuera de esta etapa la creación de envíos, el despacho, las posiciones GPS, el registro de intentos y el mapa de fallos.
