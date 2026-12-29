import { mapa } from '../../api';
import { useAsync } from '../../hooks/useAsync.js';
import { useDocumentTitle } from '../../hooks/useDocumentTitle.js';
import { PageHeader } from '../../components/layout/PageHeader.jsx';
import { MapView } from '../../components/map/MapView.jsx';
import { ErrorState, Loading, errorKind } from '../../components/ui/States.jsx';

/** Mapa base: comunas (contorno), coberturas de los centros (relleno) y centros (marcadores con popup). */
export function Mapa() {
  useDocumentTitle('Mapa');
  const comunas = useAsync((s) => mapa.mapaComunas(s), []);
  const centros = useAsync((s) => mapa.mapaCentros(s), []);

  const coberturas = centros.data && {
    ...centros.data, features: centros.data.features.filter((f) => f.properties.tipo === 'cobertura'),
  };
  const puntos = centros.data && {
    ...centros.data, features: centros.data.features.filter((f) => f.properties.tipo === 'centro'),
  };
  const error = comunas.error ?? centros.error;
  const loading = (comunas.loading && !comunas.data) || (centros.loading && !centros.data);

  return (
    <div className="page">
      <PageHeader title="Mapa" eyebrow="Red de distribución">
        Comunas, zonas de cobertura y centros de distribución.
      </PageHeader>
      {error && (
        <ErrorState
          kind={errorKind(error)}
          title="No pudimos cargar el mapa"
          message={error.message}
          action={{ label: 'Reintentar', onClick: () => { comunas.reload(); centros.reload(); } }}
        />
      )}
      {loading && !error && <Loading label="Cargando el mapa" />}
      <MapView
        label="Mapa de centros y coberturas"
        layers={[
          { id: 'comunas', data: comunas.data },
          { id: 'cobertura', data: coberturas },
          { id: 'centros', data: puntos },
        ]}
      />
      <p className="map-legend">
        <span><i className="k-comuna" />Comuna</span>
        <span><i className="k-cobertura" />Cobertura del centro</span>
        <span><i className="k-centro" />Centro de distribución</span>
      </p>
    </div>
  );
}
