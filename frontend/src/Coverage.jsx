import React, { useEffect, useRef } from "react";
import L from "leaflet";
import "leaflet/dist/leaflet.css";

export default function Coverage({ data }) {
  const container = useRef(null);
  useEffect(() => {
    const map = L.map(container.current).setView([-33.45, -70.65], 11);
    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      attribution:
        '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>',
    }).addTo(map);
    const areas = L.geoJSON(data, {
      style: (feature) => ({
        color: feature.properties.centroId % 2 ? "#264ee9" : "#008670",
        weight: 2,
      }),
      pointToLayer: (_, point) =>
        L.circleMarker(point, { radius: 8, fillOpacity: 1 }),
      onEachFeature(feature, layer) {
        const label = document.createElement("strong");
        label.textContent = feature.properties.nombre;
        layer.bindTooltip(label, {
          permanent: feature.properties.tipo === "centro",
          direction: "top",
        });
      },
    }).addTo(map);
    if (areas.getBounds().isValid())
      map.fitBounds(areas.getBounds(), { padding: [24, 24], maxZoom: 15 });
    return () => map.remove();
  }, [data]);
  return (
    <div
      ref={container}
      className="map"
      aria-label="Cobertura de los centros de distribución"
    />
  );
}
