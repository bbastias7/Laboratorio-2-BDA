import { get } from './http.js';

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
