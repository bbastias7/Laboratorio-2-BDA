import { useEffect, useMemo } from 'react';
import { circleMarker } from 'leaflet';
import { CircleMarker, GeoJSON, MapContainer, TileLayer, useMap, useMapEvents } from 'react-leaflet';
import 'leaflet/dist/leaflet.css';

/** Santiago de Chile, as [lat, lng] (Leaflet order; GeoJSON data stays [lng, lat]). */
export const SANTIAGO_CENTER = [-33.4489, -70.6693];

const EMPTY = Object.freeze([]);

/**
 * Per-tipo styling. Colours live in CSS (src/styles/map.css, design tokens) through `className`, because SVG
 * presentation attributes cannot resolve var(), so the map follows light/dark theme without JS.
 */
function styleFor(feature) {
  // Points keep the className set by pointToLayer.
  if (feature.geometry?.type === 'Point') return {};
  switch (feature.properties?.tipo) {
    case 'cobertura': return { className: 'map-shape map-cobertura', weight: 2 };
    case 'ruta': case 'restante': return { className: `map-shape map-ruta map-serie-${(feature.properties.serie ?? 0) % 4}`, weight: 4 };
    case 'fallidas': return { className: 'map-shape map-fallidas', weight: 1, fillOpacity: 0.08 + 0.0072 * feature.properties.tasaFallo };
    default: return { className: 'map-shape map-comuna', weight: 1 };
  }
}

/** Points are circle markers (SVG, themed by CSS) instead of image markers. */
const pointToLayer = (feature, latlng) => {
  const { tipo, serie = 0 } = feature.properties ?? {};
  const kind = tipo === 'parada' ? `map-parada map-serie-${serie % 4}` : tipo === 'vehiculo' ? 'map-vehiculo' : 'map-centro';
  return circleMarker(latlng, { radius: tipo === 'parada' ? 6 : 9, weight: 2, className: `map-shape ${kind}` });
};

function popupText(feature) {
  const { nombre, ciudad, tipo, orden, codigo, direccion, distanciaMetros, comuna, fallidas, intentos, tasaFallo } =
    feature.properties ?? {};
  if (tipo === 'parada') {
    return [orden && `${orden}.`, direccion ?? codigo, distanciaMetros != null && `(a ${distanciaMetros} m)`]
      .filter(Boolean).join(' ');
  }
  if (tipo === 'vehiculo') return 'Vehículo';
  if (tipo === 'fallidas') return `${comuna}: ${fallidas} fallidas de ${intentos} intentos (${tasaFallo} %)`;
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
export function MapView({ layers = EMPTY, height = '32rem', label = 'Mapa', picked, onPick }) {
  return (
    <div className="map-frame" style={{ height }} role="region" aria-label={label}>
      <MapContainer center={SANTIAGO_CENTER} zoom={11} scrollWheelZoom className="map-canvas">
        <TileLayer
          attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>'
          url="https://tile.openstreetmap.org/{z}/{x}/{y}.png"
          maxZoom={19}
        />
        {layers.filter((l) => l.data?.features?.length).map((l) => (
          <FeatureLayer key={l.id} data={l.data} popups={!onPick} />
        ))}
        <AutoResize />
        {onPick && <Picker onPick={onPick} />}
        {picked && (
          <CircleMarker center={[picked.coordinates[1], picked.coordinates[0]]} radius={9}
            pathOptions={{ className: 'map-shape map-picked' }} />
        )}
      </MapContainer>
    </div>
  );
}

// A bound popup stops the click from reaching the map, so picking maps have none.
function FeatureLayer({ data, popups }) {
  // react-leaflet's GeoJSON ignores prop changes after mount; a new `data` object remounts it through `key`.
  const key = useMemo(() => `${data.features.length}-${Math.random().toString(36).slice(2)}`, [data]);
  return (
    <GeoJSON
      key={key}
      data={data}
      style={styleFor}
      onEachFeature={popups ? onEachFeature : undefined}
      pointToLayer={pointToLayer}
    />
  );
}

/** Reports clicks as a GeoJSON Point ([lng, lat]). */
function Picker({ onPick }) {
  useMapEvents({ click: (e) => onPick({ type: 'Point', coordinates: [e.latlng.lng, e.latlng.lat] }) });
  return null;
}

/** Leaflet measures its container once; re-measure when it changes (e.g. a map inside a dialog). */
function AutoResize() {
  const map = useMap();
  useEffect(() => {
    const observer = new ResizeObserver(() => map.invalidateSize());
    observer.observe(map.getContainer());
    return () => observer.disconnect();
  }, [map]);
  return null;
}
