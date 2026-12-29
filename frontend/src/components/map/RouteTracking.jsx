import { useEffect, useState } from 'react';
import { mapa, rutas } from '../../api';
import { useAsync } from '../../hooks/useAsync.js';
import { explainError } from '../../lib/serverMessages.js';
import { Alert } from '../ui/Alert.jsx';
import { Button } from '../ui/Button.jsx';
import { LocationPicker } from './LocationPicker.jsx';
import { MapView } from './MapView.jsx';

/** Vehicle, pending stops and remaining route of one route, refreshed every 10 s. */
export function RouteTracking({ rutaId, reportable = false }) {
  const { data, error, reload } = useAsync((s) => mapa.seguimientoRuta(rutaId, s), [rutaId]);
  const [view, setView] = useState(null);
  const [position, setPosition] = useState(null);
  const [message, setMessage] = useState(null);

  // Keep the last map while the next poll is in flight.
  useEffect(() => { if (data) setView(data); }, [data]);
  useEffect(() => { setView(null); }, [rutaId]);
  useEffect(() => {
    const timer = setInterval(reload, 10000);
    return () => clearInterval(timer);
  }, [reload]);

  const report = async () => {
    setMessage(null);
    try {
      const route = await rutas.getRuta(rutaId);
      await mapa.reportarPosicion(route.vehiculoId, position);
      setMessage({ tone: 'success', text: 'Posición registrada' });
      reload();
    } catch (err) {
      setMessage({ tone: 'danger', text: explainError(err).message });
    }
  };

  const stops = view?.features.filter((f) => f.properties.tipo === 'parada') ?? [];
  return (
    <section aria-label={`Seguimiento de la ruta ${rutaId}`}>
      {error && <Alert tone="danger" title="No pudimos cargar el seguimiento">{error.message}</Alert>}
      {view && (
        <p role="status">
          Distancia restante: <strong className="mono">{(view.distanciaRestanteMetros / 1000).toFixed(2)} km</strong> ·{' '}
          {stops.length} {stops.length === 1 ? 'parada pendiente' : 'paradas pendientes'}
        </p>
      )}
      <MapView label={`Mapa de la ruta ${rutaId}`} height="22rem" layers={[{ id: 'seguimiento', data: view }]} />
      {reportable && (
        <>
          <LocationPicker value={position} onChange={setPosition} />
          <Button variant="secondary" onClick={report} disabled={!position}>Reportar posición del vehículo</Button>
          {message && <Alert tone={message.tone} live="status" title={message.text} />}
        </>
      )}
    </section>
  );
}
