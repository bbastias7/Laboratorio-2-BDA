import { useState } from 'react';
import { centros, mapa, rutas } from '../../api';
import { useAsync } from '../../hooks/useAsync.js';
import { useDocumentTitle } from '../../hooks/useDocumentTitle.js';
import { PageHeader } from '../../components/layout/PageHeader.jsx';
import { MapView } from '../../components/map/MapView.jsx';
import { RouteTracking } from '../../components/map/RouteTracking.jsx';
import { Alert } from '../../components/ui/Alert.jsx';
import { Button } from '../../components/ui/Button.jsx';
import { Field, Select } from '../../components/ui/Field.jsx';
import { explainError } from '../../lib/serverMessages.js';

/** Plans balanced routes per vehicle (ST_ClusterKMeans) and follows any route in real time. */
export function RutasMapa() {
  useDocumentTitle('Rutas en mapa');
  const lista = useAsync((s) => centros.listCentros(s), []);
  const routes = useAsync((s) => rutas.listRutas(s), []);
  const [centro, setCentro] = useState('');
  const [plan, setPlan] = useState(null);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  const [tracked, setTracked] = useState('');

  const optimize = async () => {
    setBusy(true);
    setError(null);
    try {
      const result = await mapa.optimizarRutas(Number(centro));
      const ids = [...new Set(result.features.map((f) => f.properties.rutaId))];
      result.features.forEach((f) => { f.properties.serie = ids.indexOf(f.properties.rutaId); });
      setPlan(result);
      routes.reload();
    } catch (err) {
      setError(explainError(err));
    } finally {
      setBusy(false);
    }
  };

  const planned = plan?.features.filter((f) => f.properties.tipo === 'ruta') ?? [];
  return (
    <div className="page">
      <PageHeader title="Rutas en mapa" eyebrow="Despachador">
        Genera rutas equilibradas por vehículo y sigue su avance.
      </PageHeader>

      <section className="section">
        <Field label="Centro de distribución">
          <Select value={centro} onChange={(e) => setCentro(e.target.value)}>
            <option value="">Elige un centro</option>
            {(lista.data ?? []).map((c) => <option key={c.centroDistId} value={c.centroDistId}>{c.nombre}</option>)}
          </Select>
        </Field>
        <Button variant="primary" icon="route" loading={busy} disabled={!centro} onClick={optimize}>Optimizar rutas</Button>
        {error && <Alert tone="danger" title="No se pudieron generar las rutas" detail={error.detail}>{error.message}</Alert>}
        {plan && (
          <>
            <ul>
              {planned.map((f) => (
                <li key={f.properties.rutaId}>
                  Ruta {f.properties.rutaId} · {f.properties.patente} · {f.properties.repartidor} ·{' '}
                  {plan.features.filter((s) => s.properties.tipo === 'parada' && s.properties.rutaId === f.properties.rutaId).length} paradas ·{' '}
                  {(f.properties.distanciaMetros / 1000).toFixed(2)} km
                </li>
              ))}
            </ul>
            {plan.sinAsignar > 0 && <Alert tone="warning" title={`${plan.sinAsignar} paquetes no cupieron en ningún vehículo`} />}
            <MapView label="Rutas generadas" layers={[{ id: 'plan', data: plan }]} />
          </>
        )}
      </section>

      <section className="section">
        <h2>Seguimiento en tiempo real</h2>
        <Field label="Ruta">
          <Select value={tracked} onChange={(e) => setTracked(e.target.value)}>
            <option value="">Elige una ruta</option>
            {(routes.data ?? []).map((r) => <option key={r.rutaId} value={r.rutaId}>Ruta {r.rutaId}</option>)}
          </Select>
        </Field>
        {tracked && <RouteTracking rutaId={Number(tracked)} />}
      </section>
    </div>
  );
}
