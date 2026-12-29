import { useState } from 'react';
import { Button } from '../ui/Button.jsx';
import { MapView } from './MapView.jsx';

/** GPS position as a GeoJSON Point: from the device, or marked by hand on the map (demo). */
export function LocationPicker({ value, onChange }) {
  const [error, setError] = useState(null);
  const locate = () => {
    setError(null);
    if (!navigator.geolocation) return setError('Este dispositivo no entrega ubicación; márcala en el mapa.');
    navigator.geolocation.getCurrentPosition(
      (p) => onChange({ type: 'Point', coordinates: [p.coords.longitude, p.coords.latitude] }),
      () => setError('No pudimos leer tu ubicación; márcala en el mapa.'),
      { enableHighAccuracy: true, timeout: 10000 },
    );
  };
  return (
    <div>
      <Button variant="secondary" icon="pin" onClick={locate}>Usar mi ubicación</Button>
      <p className="notice">
        {value ? `Posición: ${value.coordinates[1].toFixed(5)}, ${value.coordinates[0].toFixed(5)}` : 'Sin posición: usa el GPS o haz clic en el mapa.'}
      </p>
      {error && <p className="field-msg" role="alert">{error}</p>}
      <MapView label="Mapa para marcar tu posición" height="16rem" picked={value} onPick={onChange} />
    </div>
  );
}
