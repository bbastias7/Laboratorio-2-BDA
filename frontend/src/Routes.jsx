import React, { useEffect, useState } from "react";
import { get, post } from "./api";
import MapView, { color } from "./MapView";
import useData from "./useData";

const REFRESH_MS = 10000;

const routeStyle = (feature) => {
  const { tipo, rutaId = 0 } = feature.properties;
  if (tipo === "vehiculo") return { color: "#111827", radius: 10 };
  if (tipo === "restante") return { color: "#c2410c", weight: 4 };
  if (tipo === "ruta") return { color: color(rutaId), weight: 3, dashArray: "6 6" };
  return { color: color(rutaId), weight: 2 };
};

const tooltip = (p) =>
  p.tipo === "entrega"
    ? p.orden + ". " + p.codigo.slice(0, 11)
    : p.tipo === "vehiculo"
      ? "Vehículo"
      : p.tipo === "ruta" && p.patente
        ? p.patente + " · " + p.repartidor
        : "";

export default function Routes({ role, centers, revision }) {
  const driver = role === "repartidor";
  const [version, setVersion] = useState(0);
  const [selected, select] = useState(null);
  const [center, setCenter] = useState(centers[0]?.id);
  const [plan, setPlan] = useState(null);
  const [position, setPosition] = useState(null);
  const [message, report] = useState("");
  const [busy, setBusy] = useState(false);

  const list = useData(
    (signal) => get("/rutas", signal),
    "routes",
    revision + "-" + version,
  );
  const routes = list.data || [];
  const current = routes.find((r) => r.id === selected);
  const tracking = useData(
    (signal) =>
      selected ? get("/rutas/" + selected + "/seguimiento", signal) : null,
    selected,
    revision + "-" + version,
  );

  useEffect(() => {
    if (!selected) return;
    const timer = setInterval(() => setVersion((v) => v + 1), REFRESH_MS);
    return () => clearInterval(timer);
  }, [selected]);

  async function run(action, success) {
    setBusy(true);
    report("");
    try {
      await action();
      report(success);
    } catch (error) {
      report(error.message);
    }
    setBusy(false);
    setVersion((v) => v + 1);
  }

  function open(id) {
    select(id);
    setPlan(null);
    setPosition(null);
    report("");
  }

  const point = () => ({ type: "Point", coordinates: position });
  const locate = () =>
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => setPosition([coords.longitude, coords.latitude]),
      () => report("No se pudo leer el GPS. Marca tu posición en el mapa."),
    );
  const attempt = (packageId, result) => {
    const reason =
      result === "Fallido" ? prompt("Motivo del intento fallido") : undefined;
    if (result === "Fallido" && !reason?.trim()) return;
    run(
      () =>
        post("/rutas/" + selected + "/paquetes/" + packageId + "/intentos", {
          resultado: result,
          posicion: point(),
          motivo: reason,
        }),
      "Intento registrado.",
    );
  };

  const deliveries = (tracking.data?.features || []).filter(
    (f) => f.properties.tipo === "entrega",
  );
  const active = current?.estado === "En reparto";

  return (
    <div className="layout centers">
      <article>
        {!driver && (
          <div className="controls">
            <select
              aria-label="Centro a planificar"
              value={center}
              onChange={(e) => setCenter(Number(e.target.value))}
            >
              {centers.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.nombre}
                </option>
              ))}
            </select>
            <button
              className="action"
              disabled={busy}
              onClick={() =>
                run(async () => {
                  const result = await post("/centros/" + center + "/rutas");
                  select(null);
                  setPlan(result);
                }, "Rutas creadas.")
              }
            >
              Planificar rutas
            </button>
          </div>
        )}
        {plan?.sinAsignar > 0 && (
          <p>{plan.sinAsignar} paquetes no caben en los vehículos disponibles.</p>
        )}
        <div className="list">
          {routes.map((r) => (
            <button
              key={r.id}
              className="shipment"
              aria-pressed={r.id === selected}
              onClick={() => open(r.id)}
            >
              <span>
                <b>Ruta {r.id}</b>
                <code>
                  Centro {r.centroId} · vehículo {r.vehiculoId}
                </code>
              </span>
              <span className="badge" data-state={r.estado}>
                {r.estado}
              </span>
            </button>
          ))}
        </div>
        {current?.estado === "Planificada" && (
          <button
            className="action"
            disabled={busy}
            onClick={() =>
              run(() => post("/rutas/" + selected + "/iniciar"), "Ruta iniciada.")
            }
          >
            Iniciar ruta
          </button>
        )}
        {driver && active && (
          <section>
            <p>
              Posición:{" "}
              {position
                ? position[1] + ", " + position[0]
                : "usa el GPS o haz clic en el mapa"}
            </p>
            <div className="controls">
              <button className="action" onClick={locate}>
                Usar mi GPS
              </button>
              <button
                className="action"
                disabled={!position || busy}
                onClick={() =>
                  run(
                    () => post("/rutas/" + selected + "/posiciones", point()),
                    "Posición enviada.",
                  )
                }
              >
                Enviar posición
              </button>
            </div>
          </section>
        )}
        <p role="status">{message || list.error || tracking.error}</p>
        {current && (
          <ol>
            {deliveries.map(({ properties: p }) => (
              <li key={p.paqueteId}>
                <b>
                  {p.orden}. {p.direccion}
                </b>
                <p>
                  {p.distanciaRecorridoMetros == null
                    ? "Sin posición del vehículo todavía"
                    : "A " +
                      (p.distanciaRecorridoMetros / 1000).toFixed(2) +
                      " km por la ruta (" +
                      (p.distanciaMetros / 1000).toFixed(2) +
                      " km en línea recta)"}
                </p>
                {driver && active && (
                  <div className="controls">
                    <button
                      className="action"
                      disabled={!position || busy}
                      onClick={() => attempt(p.paqueteId, "Entregado")}
                    >
                      Entregado
                    </button>
                    <button
                      className="action"
                      disabled={!position || busy}
                      onClick={() => attempt(p.paqueteId, "Fallido")}
                    >
                      Fallido
                    </button>
                  </div>
                )}
              </li>
            ))}
          </ol>
        )}
      </article>
      <MapView
        data={selected ? tracking.data : plan}
        fitKey={selected || (plan ? "plan" : "empty")}
        style={routeStyle}
        tooltip={tooltip}
        picked={position}
        onPick={driver ? setPosition : undefined}
        label="Mapa de rutas"
      />
    </div>
  );
}
