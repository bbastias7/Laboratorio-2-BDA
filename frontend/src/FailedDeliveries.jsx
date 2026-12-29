import React, { useState } from "react";
import { get, post } from "./api";
import MapView from "./MapView";
import useData from "./useData";

const shade = (share) =>
  share === 0 ? "#e5e7eb" : share < 0.34 ? "#fcd34d" : share < 0.67 ? "#f97316" : "#b91c1c";

export default function FailedDeliveries({ revision }) {
  const [version, setVersion] = useState(0);
  const [message, report] = useState("");
  const { data, error } = useData(
    (signal) => get("/reportes/entregas-fallidas", signal),
    "failed",
    revision + "-" + version,
  );
  if (!data) return <p role="status">{error || "Cargando…"}</p>;

  const max = Math.max(1, ...data.features.map((f) => f.properties.intentosFallidos));
  const style = (feature) => ({
    color: "#6b7280",
    weight: 1,
    fillColor: shade(feature.properties.intentosFallidos / max),
    fillOpacity: 0.65,
  });
  const ranking = data.features
    .map((f) => f.properties)
    .filter((p) => p.intentosFallidos > 0)
    .sort((a, b) => b.intentosFallidos - a.intentosFallidos);

  async function recalculate() {
    try {
      await post("/reportes/entregas-fallidas/actualizar");
      report("Reporte actualizado.");
      setVersion(version + 1);
    } catch (failure) {
      report(failure.message);
    }
  }

  return (
    <div className="layout centers">
      <article>
        <button className="action" onClick={recalculate}>
          Recalcular reporte
        </button>
        <p role="status">{message || error}</p>
        <p>Actualizado: {new Date(data.actualizadoEn).toLocaleString("es-CL")}</p>
        <dl>
          {ranking.map((p) => (
            <div key={p.comunaId}>
              <dt>{p.nombre}</dt>
              <dd>{p.intentosFallidos}</dd>
            </div>
          ))}
          <div>
            <dt>Fuera del mapa</dt>
            <dd>{data.sinComuna}</dd>
          </div>
        </dl>
      </article>
      <MapView
        data={data}
        style={style}
        autoFit={false}
        tooltip={(p) => p.nombre + ": " + p.intentosFallidos}
        label="Mapa de entregas fallidas por comuna"
      />
    </div>
  );
}
