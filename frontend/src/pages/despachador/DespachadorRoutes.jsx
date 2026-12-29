import { Navigate, Route, Routes } from 'react-router-dom';
import { DespachadorHome } from './DespachadorHome.jsx';
import { AsignarRuta } from './AsignarRuta.jsx';
import { Mantenedores } from './Mantenedores.jsx';
import { Auditoria } from './Auditoria.jsx';
import { Reportes } from './Reportes.jsx';
import { Mapa } from './Mapa.jsx';
import { RutasMapa } from './RutasMapa.jsx';

// Routes under /despachador/*. Links live in src/nav.js.
export function DespachadorRoutes() {
  return (
    <Routes>
      <Route index element={<DespachadorHome />} />
      <Route path="rutas/mapa" element={<RutasMapa />} />
      <Route path="rutas/asignar" element={<AsignarRuta />} />
      <Route path="mantenedores/*" element={<Mantenedores />} />
      <Route path="auditoria" element={<Auditoria />} />
      <Route path="reportes" element={<Reportes />} />
      <Route path="mapa" element={<Mapa />} />
      <Route path="*" element={<Navigate to="/despachador" replace />} />
    </Routes>
  );
}
