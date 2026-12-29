import { get, post } from './http.js';

/**
 * @typedef {{type:'Feature', geometry:object, properties:object}} GeoFeature
 * @typedef {{type:'FeatureCollection', features:GeoFeature[]}} FeatureCollection
 * Coordinates are GeoJSON [lng, lat]. Any authenticated role may read these layers.
 */

/**
 * GET /api/mapa/centros. Point features (properties: id, nombre, ciudad, tipo="centro") and MultiPolygon
 * features (properties: centroId, nombre, tipo="cobertura").
 * @returns {Promise<FeatureCollection>}
 */
export const mapaCentros = (signal) => get('/api/mapa/centros', undefined, signal);

/** GET /api/mapa/comunas. MultiPolygon features (properties: id, nombre). @returns {Promise<FeatureCollection>} */
export const mapaComunas = (signal) => get('/api/mapa/comunas', undefined, signal);

/** POST /api/ruta/optimizar (despachador): balanced routes per free vehicle, as a FeatureCollection. */
export const optimizarRutas = (centroDistId) => post('/api/ruta/optimizar', { centroDistId });
/** GET /api/ruta/{id}/seguimiento: vehicle, pending stops, remaining route and distance. */
export const seguimientoRuta = (rutaId, signal) => get(`/api/ruta/${rutaId}/seguimiento`, undefined, signal);
/** POST /api/vehiculos/{id}/posicion (repartidor). */
export const reportarPosicion = (vehiculoId, ubicacion) => post(`/api/vehiculos/${vehiculoId}/posicion`, { ubicacion });
/** GET /api/reportes/entregas-fallidas (despachador). */
export const entregasFallidas = (signal) => get('/api/reportes/entregas-fallidas', undefined, signal);
