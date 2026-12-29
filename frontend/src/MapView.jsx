import React, { useEffect, useRef } from "react";
import L from "leaflet";
import "leaflet/dist/leaflet.css";

const palette = ["#264ee9", "#008670", "#c2410c", "#9333ea", "#be123c", "#0e7490"];
export const color = (id) => palette[id % palette.length];

const defaultStyle = (feature) => ({
  color: color(feature.properties.centroId || 0),
  weight: 2,
});

// Draws a GeoJSON FeatureCollection. GeoJSON is [lng, lat]; Leaflet uses [lat, lng].
export default function MapView({
  data,
  label,
  style = defaultStyle,
  tooltip = (p) => p.nombre,
  picked,
  onPick,
  fitKey,
  autoFit = true,
}) {
  const container = useRef(null);
  const state = useRef({});
  const pick = useRef(onPick);
  pick.current = onPick;

  useEffect(() => {
    const map = L.map(container.current).setView([-33.45, -70.65], 11);
    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      attribution:
        '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>',
    }).addTo(map);
    map.on("click", ({ latlng }) =>
      pick.current?.([+latlng.lng.toFixed(6), +latlng.lat.toFixed(6)]),
    );
    state.current = { map };
    return () => map.remove();
  }, []);

  // The layer is replaced on new data, but the view only moves when `fitKey` changes.
  useEffect(() => {
    const { map, layer, fitted } = state.current;
    layer?.remove();
    if (!data) return;
    const next = L.geoJSON(data, {
      style,
      pointToLayer: (_, point) =>
        L.circleMarker(point, { radius: 7, fillOpacity: 0.9 }),
      onEachFeature(feature, item) {
        const text = tooltip(feature.properties);
        if (!text) return;
        const node = document.createElement("strong");
        node.textContent = text;
        item.bindTooltip(node, {
          permanent: feature.properties.tipo === "centro",
          direction: "top",
        });
      },
    }).addTo(map);
    state.current.layer = next;
    const key = fitKey ?? "once";
    if (autoFit && fitted !== key && next.getBounds().isValid()) {
      map.fitBounds(next.getBounds(), { padding: [24, 24], maxZoom: 15 });
      state.current.fitted = key;
    }
  }, [data, style]);

  useEffect(() => {
    if (!picked) return;
    const marker = L.marker([picked[1], picked[0]], {
      icon: L.divIcon({ className: "pin", iconSize: [18, 18] }),
    }).addTo(state.current.map);
    return () => marker.remove();
  }, [picked]);

  return <div ref={container} className="map" aria-label={label} />;
}
