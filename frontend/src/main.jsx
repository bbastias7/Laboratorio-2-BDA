import React, { useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import {
  Package,
  ArrowRight,
  MapPin,
  LogOut,
  Search,
  ChevronRight,
  Warehouse,
  RefreshCw,
  Truck,
  History,
  LockKeyhole,
  PlusCircle,
  Route,
  TriangleAlert,
} from "lucide-react";
import { session, get, packages } from "./api";
import MapView from "./MapView";
import NewShipment from "./NewShipment";
import Routes from "./Routes";
import FailedDeliveries from "./FailedDeliveries";
import useData from "./useData";
import "./style.css";

const root = createRoot(document.querySelector("#root"));
const date = (value) =>
  new Date(value).toLocaleString("es-CL", {
    dateStyle: "medium",
    timeStyle: "short",
  });
const brand = (
  <strong className="brand">
    <Package size={32} />
    Nexo
  </strong>
);
function Login({ error }) {
  return (
    <div className="login">
      <section>
        {brand}
        <div>
          <small>PORTAL DE LOGÍSTICA</small>
          <h1>
            Tus envíos,
            <br />
            paso a paso.
          </h1>
          <p>
            Consulta el estado de tus paquetes, revisa su historial y explora la
            cobertura de los centros de distribución.
          </p>
          {error ? (
            <button className="primary" onClick={() => location.reload()}>
              Reintentar conexión
            </button>
          ) : (
            <button className="primary" onClick={() => session.login()}>
              Iniciar sesión <ArrowRight />
            </button>
          )}
          <p className="secure">
            <LockKeyhole size={15} />
            {error
              ? "No se pudo conectar con Keycloak."
              : "Acceso seguro con Keycloak"}
          </p>
        </div>
        <footer>Grupo 5 · Laboratorio 2 BDA</footer>
      </section>
      <aside aria-hidden="true">
        <img src="/parcel.svg" alt="" />
      </aside>
    </div>
  );
}

function Pending({ error }) {
  return <p role="status">{error || "Cargando…"}</p>;
}
function Status({ value }) {
  return (
    <span className="badge" data-state={value}>
      {value}
    </span>
  );
}
function Detail({ item, centers, revision }) {
  const { data, error } = useData(
    (signal) => get("/paquetes/" + item.id + "/eventos", signal),
    item.id,
    revision,
  );
  return (
    <article>
      <div className="row">
        <small>DETALLE DEL ENVÍO</small>
        <Status value={item.estado} />
      </div>
      <h3>{item.codigo}</h3>
      <dl>
        {[
          ["Destino", item.direccionDestino],
          [
            "Centro",
            centers.find((c) => c.id === item.centroId)?.nombre ||
              item.centroId,
          ],
          ["Fecha de compromiso", date(item.fechaCompromiso)],
          ["Peso y volumen", item.peso + " kg · " + item.volumen + " m³"],
        ].map(([name, value]) => (
          <div key={name}>
            <dt>{name}</dt>
            <dd>{value}</dd>
          </div>
        ))}
      </dl>
      <h2>
        <History />
        Historial
      </h2>
      {!data ? (
        <Pending error={error} />
      ) : !data.length ? (
        <p>Sin eventos todavía.</p>
      ) : (
        <ol>
          {data
            .slice()
            .reverse()
            .map((e) => (
              <li key={e.id}>
                <b>{e.estado}</b>
                <p>{e.descripcion}</p>
                <time>{date(e.fecha)}</time>
              </li>
            ))}
        </ol>
      )}
    </article>
  );
}
function Shipments({ items, centers, revision }) {
  const [query, search] = useState("");
  const [state, filter] = useState("");
  const [id, select] = useState(null);
  const results = items.filter(
    (p) =>
      (!state || state === p.estado) &&
      (p.codigo + " " + p.direccionDestino)
        .toLowerCase()
        .includes(query.trim().toLowerCase()),
  );
  const current = results.find((p) => p.id === id) || results[0];
  return (
    <div className="layout">
      <article>
        <div className="controls">
          <label>
            <Search size={19} />
            <input
              aria-label="Buscar paquetes"
              placeholder="Código o dirección"
              value={query}
              onChange={(e) => search(e.target.value)}
            />
          </label>
          <select
            aria-label="Filtrar estado"
            value={state}
            onChange={(e) => filter(e.target.value)}
          >
            <option value="">Todos los estados</option>
            {[...new Set(items.map((p) => p.estado))].map((s) => (
              <option key={s}>{s}</option>
            ))}
          </select>
        </div>
        <p>
          {results.length} {results.length === 1 ? "paquete" : "paquetes"}
        </p>
        <div className="list">
          {results.map((p) => (
            <button
              className="shipment"
              key={p.id}
              aria-pressed={current.id === p.id}
              onClick={() => select(p.id)}
            >
              <Package />
              <span>
                <b>{p.direccionDestino}</b>
                <code>{p.codigo}</code>
              </span>
              <Status value={p.estado} />
              <ChevronRight size={18} />
            </button>
          ))}
        </div>
        {!current && (
          <p>
            {items.length
              ? "Prueba otro código, dirección o estado."
              : "No tienes paquetes disponibles."}
          </p>
        )}
      </article>
      {current && (
        <Detail
          key={current.id}
          item={current}
          centers={centers}
          revision={revision}
        />
      )}
    </div>
  );
}
const views = [
  { id: "shipments", label: "Envíos", title: "Seguimiento de envíos", icon: Truck },
  { id: "new", label: "Nuevo envío", title: "Nuevo envío", icon: PlusCircle, roles: ["cliente"] },
  { id: "routes", label: "Rutas", title: "Rutas de reparto", icon: Route, roles: ["despachador", "repartidor"] },
  { id: "centers", label: "Centros", title: "Centros y cobertura", icon: MapPin },
  { id: "failed", label: "Fallidas", title: "Entregas fallidas por comuna", icon: TriangleAlert, roles: ["despachador"] },
];

function Dashboard() {
  const [view, show] = useState("shipments");
  const [revision, refresh] = useState(0);
  const { data, error } = useData(
    (signal) =>
      Promise.all([
        get("/perfil", signal),
        get("/centros", signal),
        view === "centers" || view === "new"
          ? get("/centros/mapa", signal)
          : view === "shipments"
            ? packages(signal)
            : null,
      ]),
    view,
    revision,
  );
  const [user, centers, content] = data || [];
  const [profile, setProfile] = useState(null);
  useEffect(() => {
    if (user) setProfile(user);
  }, [user]);

  let page;
  if (!data) page = <Pending error={error} />;
  else if (view === "shipments")
    page = <Shipments items={content} centers={centers} revision={revision} />;
  else if (view === "new")
    page = <NewShipment coverage={content} onCreated={() => show("shipments")} />;
  else if (view === "routes")
    page = <Routes role={user.rol} centers={centers} revision={revision} />;
  else if (view === "failed") page = <FailedDeliveries revision={revision} />;
  else
    page = (
      <div className="layout centers">
        <article>
          <h2>
            <Warehouse />
            Centros de distribución
          </h2>
          {centers.map((c) => (
            <section key={c.id}>
              <b>{c.nombre}</b>
              <p>
                {c.direccion}, {c.ciudad}
              </p>
            </section>
          ))}
        </article>
        <MapView data={content} label="Cobertura de los centros de distribución" />
      </div>
    );

  return (
    <>
      <header>
        {brand}
        <nav>
          {views
            .filter((v) => !v.roles || v.roles.includes(profile?.rol))
            .map(({ id, label, icon: Icon }) => (
              <button key={id} aria-pressed={view === id} onClick={() => show(id)}>
                <Icon />
                {label}
              </button>
            ))}
        </nav>
        <div className="account">
          {profile && (
            <span>
              {profile.nombre}
              <em>{profile.rol}</em>
            </span>
          )}
          <button
            title="Cerrar sesión"
            aria-label="Cerrar sesión"
            onClick={() =>
              session.logout({ redirectUri: location.origin + "/" })
            }
          >
            <LogOut />
          </button>
        </div>
      </header>
      <main>
        <div className="row">
          <h1>{views.find((v) => v.id === view).title}</h1>
          <button
            className="refresh"
            aria-label="Actualizar"
            onClick={() => refresh(revision + 1)}
          >
            <RefreshCw size={17} />
            Actualizar
          </button>
        </div>
        {page}
      </main>
    </>
  );
}
session.onAuthLogout = () => root.render(<Login />);
session
  .init({ onLoad: "check-sso", pkceMethod: "S256", checkLoginIframe: false })
  .then((active) => root.render(active ? <Dashboard /> : <Login />))
  .catch(() => root.render(<Login error />));
