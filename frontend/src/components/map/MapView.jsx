import { useMemo } from 'react';
import { circleMarker } from 'leaflet';
import { GeoJSON, MapContainer, TileLayer } from 'react-leaflet';
import 'leaflet/dist/leaflet.css';

/** Santiago de Chile, as [lat, lng] (Leaflet order; GeoJSON data stays [lng, lat]). */
export const SANTIAGO_CENTER = [-33.4489, -70.6693];

const EMPTY = Object.freeze([]);

/**
 * Per-tipo styling. Colours live in CSS (src/styles/map.css, design tokens) through `className`, because SVG
 * presentation attributes cannot resolve var(), so the map follows light/dark theme without JS.
 */
function styleFor(feature) {
  switch (feature.properties?.tipo) {
    case 'cobertura': return { className: 'map-shape map-cobertura', weight: 2 };
    default: return { className: 'map-shape map-comuna', weight: 1 };
  }
}

/** Points are circle markers (SVG, themed by CSS) instead of image markers. */
const pointToLayer = (feature, latlng) =>
  circleMarker(latlng, { radius: 8, weight: 2, className: 'map-shape map-centro' });

function popupText(feature) {
  const { nombre, ciudad } = feature.properties ?? {};
  return nombre ? (ciudad ? `${nombre} (${ciudad})` : nombre) : null;
}

/** Binds a text popup per feature (textContent-safe: nombre comes from the database). */
function onEachFeature(feature, layer) {
  const text = popupText(feature);
  if (!text) return;
  const node = document.createElement('span');
  node.textContent = text;
  layer.bindPopup(node);
}

/**
 * Reusable Leaflet map over OpenStreetMap tiles.
 *
 * @param {{layers: {id:string, data:object|null, tipo?:string}[], height?:string, label?:string}} props
 *   `layers`: GeoJSON FeatureCollections drawn in array order (first = bottom). Features are styled by
 *   `properties.tipo`: "cobertura" filled, "centro" circle markers with a popup, anything else (comunas) outline.
 *   Points use CircleMarker, which avoids Leaflet's default-marker-icon bundler bug.
 */
export function MapView({ layers = EMPTY, height = '32rem', label = 'Mapa' }) {
  return (
    <div className="map-frame" style={{ height }} role="region" aria-label={label}>
      <MapContainer center={SANTIAGO_CENTER} zoom={11} scrollWheelZoom className="map-canvas">
        <TileLayer
          attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>'
          url="https://tile.openstreetmap.org/{z}/{x}/{y}.png"
          maxZoom={19}
        />
        {layers.filter((l) => l.data?.features?.length).map((l) => (
          <FeatureLayer key={l.id} data={l.data} />
        ))}
      </MapContainer>
    </div>
  );
}

function FeatureLayer({ data }) {
  // react-leaflet's GeoJSON ignores prop changes after mount; a new `data` object remounts it through `key`.
  const key = useMemo(() => `${data.features.length}-${Math.random().toString(36).slice(2)}`, [data]);
  return (
    <GeoJSON
      key={key}
      data={data}
      style={styleFor}
      onEachFeature={onEachFeature}
      pointToLayer={pointToLayer}
    />
  );
}
