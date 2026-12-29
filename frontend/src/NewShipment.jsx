import React, { useState } from "react";
import { post } from "./api";
import MapView from "./MapView";

export default function NewShipment({ coverage, onCreated }) {
  const [destination, pick] = useState(null);
  const [status, report] = useState("");
  const [sending, setSending] = useState(false);

  async function submit(event) {
    event.preventDefault();
    if (!destination) return report("Marca el destino en el mapa.");
    const form = new FormData(event.target);
    setSending(true);
    try {
      await post("/paquetes", {
        direccionDestino: form.get("direccion"),
        destino: { type: "Point", coordinates: destination },
        peso: Number(form.get("peso")),
        volumen: Number(form.get("volumen")),
        fechaCompromiso: new Date(form.get("fecha")).toISOString(),
      });
      onCreated();
    } catch (error) {
      report(error.message);
      setSending(false);
    }
  }

  return (
    <div className="layout centers">
      <article>
        <form onSubmit={submit}>
          <p>
            Haz clic en el mapa para marcar el destino. El centro de distribución
            se asigna según la cobertura que lo contiene.
          </p>
          <label>
            Dirección
            <input name="direccion" required maxLength={255} />
          </label>
          <label>
            Peso (kg)
            <input name="peso" type="number" min="0.01" step="0.01" required />
          </label>
          <label>
            Volumen (m³)
            <input name="volumen" type="number" min="0.01" step="0.01" required />
          </label>
          <label>
            Fecha de compromiso
            <input name="fecha" type="datetime-local" required />
          </label>
          <p>
            Destino:{" "}
            {destination
              ? destination[1] + ", " + destination[0]
              : "sin marcar"}
          </p>
          <button className="primary" disabled={sending}>
            Crear envío
          </button>
          <p role="status">{status}</p>
        </form>
      </article>
      <MapView
        data={coverage}
        picked={destination}
        onPick={pick}
        label="Mapa para elegir el destino"
      />
    </div>
  );
}
