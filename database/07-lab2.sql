-- Laboratorio 2: reglas geoespaciales (F1 a F5). Se ejecuta después de 01..06.

-- F1. Asignación automática de centro: la cobertura que contiene el destino (ST_Contains);
-- si hay solapamiento, el centro más cercano. Sin cobertura, P2001.
CREATE PROCEDURE crear_envio(
    IN p_cliente_id INT, IN p_peso NUMERIC, IN p_volumen NUMERIC, IN p_direccion VARCHAR,
    IN p_destino geometry, IN p_fecha_compromiso TIMESTAMP, INOUT p_paquete_id INT DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE v_centro INT;
BEGIN
    SELECT id INTO v_centro FROM centro_distribucion
     WHERE ST_Contains(cobertura, p_destino)
     ORDER BY ST_Distance(ubicacion::geography, p_destino::geography), id
     LIMIT 1;
    IF v_centro IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P2001', MESSAGE = 'La dirección está fuera de las zonas de cobertura';
    END IF;

    INSERT INTO paquete (peso, volumen, direccion_destino, ubicacion_destino, fecha_compromiso, cliente_id, centro_id)
    VALUES (p_peso, p_volumen, p_direccion, p_destino, p_fecha_compromiso, p_cliente_id, v_centro)
    RETURNING id INTO p_paquete_id;
    INSERT INTO evento_seguimiento (paquete_id, estado, descripcion)
    VALUES (p_paquete_id, 'Registrado', 'Paquete registrado y centro asignado automáticamente');
END $$;

-- El paquete de devolución (Lab 1) se dirige al centro: hereda su punto.
CREATE FUNCTION completar_destino_devolucion() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.paquete_origen_id IS NOT NULL AND NEW.ubicacion_destino IS NULL THEN
        SELECT ubicacion INTO NEW.ubicacion_destino FROM centro_distribucion WHERE id = NEW.centro_id;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER destino_devolucion BEFORE INSERT ON paquete
FOR EACH ROW EXECUTE FUNCTION completar_destino_devolucion();

CREATE FUNCTION proteger_destino_final() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.estado IN ('Entregado', 'Devuelto a origen')
       AND NEW.ubicacion_destino IS DISTINCT FROM OLD.ubicacion_destino THEN
        RAISE EXCEPTION 'No se puede cambiar el destino de un paquete en estado final' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER destino_final BEFORE UPDATE OF ubicacion_destino ON paquete
FOR EACH ROW EXECUTE FUNCTION proteger_destino_final();

-- F2. Prueba de entrega: "Entregado" exige el GPS de entrega a 100 m o menos del destino.
CREATE FUNCTION validar_entrega_gps() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_metros NUMERIC;
BEGIN
    IF NEW.ubicacion_entrega IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P2002', MESSAGE = 'La entrega requiere la ubicación GPS';
    END IF;
    IF NEW.ubicacion_destino IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P2003', MESSAGE = 'El paquete no tiene un destino georreferenciado';
    END IF;
    v_metros := ST_Distance(NEW.ubicacion_entrega::geography, NEW.ubicacion_destino::geography);
    IF v_metros > 100 THEN
        RAISE EXCEPTION USING ERRCODE = 'P2004',
            MESSAGE = format('Entrega rechazada: estás a %s m del destino (máximo 100 m)', round(v_metros));
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER entrega_gps BEFORE UPDATE OF estado ON paquete
FOR EACH ROW WHEN (NEW.estado = 'Entregado' AND OLD.estado IS DISTINCT FROM 'Entregado')
EXECUTE FUNCTION validar_entrega_gps();

-- El procedimiento del Lab 1 ahora recibe la ubicación de la entrega.
DROP PROCEDURE registrar_entrega_exitosa(INT, INT);
CREATE PROCEDURE registrar_entrega_exitosa(p_paquete_id INT, p_ruta_id INT, p_ubicacion geometry)
LANGUAGE plpgsql AS $$
DECLARE v_resultado VARCHAR;
BEGIN
    PERFORM 1 FROM paquete WHERE id = p_paquete_id FOR UPDATE;
    SELECT resultado INTO v_resultado FROM ruta_paquete
     WHERE ruta_id = p_ruta_id AND paquete_id = p_paquete_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Package % is not assigned to route %', p_paquete_id, p_ruta_id USING ERRCODE = 'P0002';
    END IF;
    IF v_resultado <> 'Pendiente' THEN
        RAISE EXCEPTION 'Assignment of package % on route % is already %',
            p_paquete_id, p_ruta_id, v_resultado USING ERRCODE = '23514';
    END IF;

    UPDATE ruta_paquete SET resultado = 'Entregado', fecha_resultado = now()
     WHERE ruta_id = p_ruta_id AND paquete_id = p_paquete_id;
    UPDATE paquete SET estado = 'Entregado', entregado_at = now(), ubicacion_entrega = p_ubicacion
     WHERE id = p_paquete_id;
    INSERT INTO evento_seguimiento (paquete_id, estado, descripcion, fecha)
    VALUES (p_paquete_id, 'Entregado', 'Entregado al destinatario', clock_timestamp());
END $$;

-- F3. Rutas equilibradas por zonas. Orden de visita de cada parada dentro de la ruta.
ALTER TABLE ruta_paquete ADD COLUMN orden INT;

-- El trigger de asignaciones del Lab 1 solo permitía resolverlas: con WHEN se deja
-- fijar el orden de una asignación pendiente sin relajar el resto de sus reglas.
DROP TRIGGER coherencia_asignacion ON ruta_paquete;
CREATE TRIGGER coherencia_asignacion BEFORE INSERT OR DELETE ON ruta_paquete
FOR EACH ROW EXECUTE FUNCTION proteger_asignacion();
CREATE TRIGGER coherencia_asignacion_cambio BEFORE UPDATE OF ruta_id, paquete_id, resultado, fecha_resultado ON ruta_paquete
FOR EACH ROW EXECUTE FUNCTION proteger_asignacion();

--   1. ST_ClusterKMeans (en UTM 19S, para medir en metros) busca k zonas,
--      k = min(vehículos libres, repartidores libres, paquetes pendientes).
--   2. KMeans no equilibra tamaños: cada paquete toma la zona más cercana con cupo
--      (máximo ceil(n/k) paquetes y la capacidad del vehículo). Si solo estorba el cupo
--      de cantidad, se supera antes que dejar el paquete fuera.
--   3. Las paradas se ordenan por vecino más cercano desde el centro.
-- Libre = sin asignaciones pendientes. Errores: P2005, P2006, P2007.
CREATE PROCEDURE planificar_rutas(IN p_centro_id INT, INOUT p_rutas INT[], INOUT p_sin_asignar INT)
LANGUAGE plpgsql AS $$
DECLARE
    v_origen geometry;
    v_vehiculos INT[];
    v_repartidores INT[];
    v_total INT;
    v_k INT;
    v_cupo INT;
    v_paq RECORD;
    v_zona RECORD;
    v_destino_zona INT;
    v_ids INT[];
    v_puntos geometry[];
    v_actual geometry;
    v_ruta INT;
BEGIN
    -- Bloquear el centro serializa los despachos concurrentes.
    SELECT ubicacion INTO v_origen FROM centro_distribucion WHERE id = p_centro_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P2005', MESSAGE = 'Centro de distribución inexistente';
    END IF;

    SELECT array_agg(v.id ORDER BY v.capacidad_peso DESC, v.id) INTO v_vehiculos FROM vehiculo v
     WHERE v.centro_id = p_centro_id AND NOT EXISTS (
        SELECT 1 FROM ruta r JOIN ruta_paquete rp ON rp.ruta_id = r.id
         WHERE r.vehiculo_id = v.id AND rp.resultado = 'Pendiente');
    SELECT array_agg(d.id ORDER BY d.id) INTO v_repartidores FROM repartidor d
     WHERE d.centro_id = p_centro_id AND NOT EXISTS (
        SELECT 1 FROM ruta r JOIN ruta_paquete rp ON rp.ruta_id = r.id
         WHERE r.repartidor_id = d.id AND rp.resultado = 'Pendiente');
    IF v_vehiculos IS NULL OR v_repartidores IS NULL OR v_origen IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P2006', MESSAGE = 'No hay vehículos o repartidores disponibles en el centro';
    END IF;

    CREATE TEMP TABLE _pendiente AS
    SELECT p.id, p.peso, p.volumen, p.ubicacion_destino AS destino,
           ST_Transform(p.ubicacion_destino, 32719) AS punto, NULL::INT AS zona
      FROM paquete p
     WHERE p.centro_id = p_centro_id AND p.estado IN ('Registrado', 'En centro', 'Reprogramado')
       AND p.ubicacion_destino IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM ruta_paquete rp WHERE rp.paquete_id = p.id AND rp.resultado = 'Pendiente');
    SELECT count(*) INTO v_total FROM _pendiente;
    IF v_total = 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P2007', MESSAGE = 'El centro no tiene paquetes pendientes por planificar';
    END IF;
    v_k := least(cardinality(v_vehiculos), cardinality(v_repartidores), v_total);
    v_cupo := ceil(v_total::numeric / v_k);

    -- Las zonas más pesadas reciben los vehículos más grandes.
    CREATE TEMP TABLE _zona AS
    WITH agrupado AS (
        SELECT peso, punto, ST_ClusterKMeans(punto, v_k) OVER () AS grupo FROM _pendiente
    ), centroide AS (
        SELECT ST_Centroid(ST_Collect(punto)) AS centro, sum(peso) AS carga FROM agrupado GROUP BY grupo
    ), numerada AS (
        SELECT row_number() OVER (ORDER BY carga DESC)::INT AS numero, centro FROM centroide
    )
    SELECT n.numero, n.centro, v.id AS vehiculo_id, v_repartidores[n.numero] AS repartidor_id,
           v.capacidad_peso AS peso_libre, v.capacidad_volumen AS volumen_libre, 0 AS paquetes
      FROM numerada n JOIN vehiculo v ON v.id = v_vehiculos[n.numero];

    -- Eligen primero los paquetes que más pierden si no quedan en su zona cercana.
    FOR v_paq IN
        SELECT p.id, p.peso, p.volumen, p.punto FROM _pendiente p
         CROSS JOIN LATERAL (
            SELECT max(d.m) - min(d.m) AS perdida
              FROM (SELECT ST_Distance(p.punto, z.centro) AS m FROM _zona z ORDER BY 1 LIMIT 2) d) x
         ORDER BY x.perdida DESC, p.id
    LOOP
        v_destino_zona := NULL;
        SELECT numero INTO v_destino_zona FROM _zona
         WHERE peso_libre >= v_paq.peso AND volumen_libre >= v_paq.volumen
         ORDER BY (paquetes >= v_cupo), ST_Distance(centro, v_paq.punto), numero
         LIMIT 1;
        IF v_destino_zona IS NOT NULL THEN
            UPDATE _pendiente SET zona = v_destino_zona WHERE id = v_paq.id;
            UPDATE _zona SET peso_libre = peso_libre - v_paq.peso, volumen_libre = volumen_libre - v_paq.volumen,
                             paquetes = paquetes + 1
             WHERE numero = v_destino_zona;
        END IF;
    END LOOP;

    p_rutas := ARRAY[]::INT[];
    FOR v_zona IN SELECT * FROM _zona WHERE paquetes > 0 ORDER BY numero LOOP
        v_ids := ARRAY[]::INT[];
        v_actual := v_origen;
        v_puntos := ARRAY[v_origen];
        LOOP
            SELECT id, destino INTO v_paq FROM _pendiente
             WHERE zona = v_zona.numero AND NOT (id = ANY (v_ids))
             ORDER BY ST_Distance(destino::geography, v_actual::geography), id
             LIMIT 1;
            EXIT WHEN NOT FOUND;
            v_ids := v_ids || v_paq.id;
            v_actual := v_paq.destino;
            v_puntos := v_puntos || v_paq.destino;
        END LOOP;

        -- Reutiliza el procedimiento del Lab 1: capacidad, estados y eventos.
        v_ruta := NULL;
        CALL asignar_ruta(p_centro_id, v_zona.repartidor_id, v_zona.vehiculo_id, now()::timestamp, v_ids, v_ruta);
        UPDATE ruta_paquete rp SET orden = o.n
          FROM unnest(v_ids) WITH ORDINALITY AS o(paquete_id, n)
         WHERE rp.ruta_id = v_ruta AND rp.paquete_id = o.paquete_id;
        UPDATE ruta SET trazado = ST_MakeLine(v_puntos) WHERE id = v_ruta;
        p_rutas := p_rutas || v_ruta;
    END LOOP;

    SELECT count(*) INTO p_sin_asignar FROM _pendiente WHERE zona IS NULL;
    DROP TABLE _pendiente, _zona;
END $$;

-- F5. Intentos de entrega fallidos por comuna, cruzados con ST_Contains.
CREATE MATERIALIZED VIEW mv_entregas_fallidas_comuna AS
SELECT c.id AS comuna_id, c.nombre,
       count(*) FILTER (WHERE rp.resultado = 'Fallido')::INT AS fallidas,
       count(rp.paquete_id)::INT AS intentos,
       coalesce(round(100.0 * count(*) FILTER (WHERE rp.resultado = 'Fallido')
                      / nullif(count(rp.paquete_id), 0), 1), 0) AS tasa_fallo,
       c.geom
  FROM comuna c
  LEFT JOIN (paquete p JOIN ruta_paquete rp ON rp.paquete_id = p.id AND rp.resultado <> 'Pendiente')
         ON ST_Contains(c.geom, p.ubicacion_destino)
 GROUP BY c.id, c.nombre, c.geom;
CREATE UNIQUE INDEX idx_mv_fallidas_comuna ON mv_entregas_fallidas_comuna (comuna_id);
CREATE INDEX idx_mv_fallidas_geom_gist ON mv_entregas_fallidas_comuna USING GIST (geom);

-- Datos de demostración: dos repartidores y dos vehículos libres para planificar rutas.
INSERT INTO usuario (nombre, email, rol, keycloak_id) VALUES
 ('repartidor3', 'repartidor3@grupo5.cl', 'repartidor', '50000000-0000-4000-8000-000000000006'),
 ('repartidor4', 'repartidor4@grupo5.cl', 'repartidor', '50000000-0000-4000-8000-000000000007');
INSERT INTO repartidor (usuario_id, centro_id)
SELECT u.id, c.id FROM usuario u CROSS JOIN centro_distribucion c
 WHERE u.email IN ('repartidor3@grupo5.cl', 'repartidor4@grupo5.cl') AND c.nombre = 'CD Santiago G5'
 ORDER BY u.email;
INSERT INTO vehiculo (patente, capacidad_peso, capacidad_volumen, centro_id)
SELECT p.patente, 100, 10, c.id FROM centro_distribucion c, (VALUES ('G5-RUTA-2'), ('G5-RUTA-3')) p(patente)
 WHERE c.nombre = 'CD Santiago G5';
REFRESH MATERIALIZED VIEW mv_entregas_fallidas_comuna;
