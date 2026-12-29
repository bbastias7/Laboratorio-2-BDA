-- Route planning and route life cycle.
BEGIN;

-- Groups the pending packages of a center into one route per free vehicle.
--   1. ST_ClusterKMeans (on UTM 19S, so distances are metric) finds k geographic zones,
--      k = min(free vehicles, free drivers, pending packages).
--   2. KMeans does not balance sizes, so packages are redistributed: each one takes the nearest
--      zone that still has room (at most ceil(n / k) packages and the vehicle weight and volume).
--      If only the package limit is in the way, the limit is exceeded before leaving it behind.
--   3. Stops are ordered by nearest neighbor starting at the center.
-- Errors: P2005 unknown center, P2006 no free vehicle or driver, P2007 nothing to plan.
CREATE PROCEDURE planificar_rutas(
    IN p_centro_id BIGINT,
    INOUT p_rutas BIGINT[],
    INOUT p_sin_asignar INTEGER
)
LANGUAGE plpgsql AS $$
DECLARE
    v_origen geometry(Point, 4326);
    v_vehiculos BIGINT[];
    v_repartidores BIGINT[];
    v_total INTEGER;
    v_k INTEGER;
    v_cupo INTEGER;
    v_paquete RECORD;
    v_zona INTEGER;
    v_ruta BIGINT;
    v_parada RECORD;
    v_actual geometry(Point, 4326);
    v_puntos geometry[];
    v_orden INTEGER;
BEGIN
    -- Locking the center serializes concurrent dispatches.
    SELECT ubicacion INTO v_origen FROM centro_distribucion WHERE id = p_centro_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P2005', MESSAGE = 'Centro de distribución inexistente';
    END IF;

    SELECT array_agg(v.id ORDER BY v.capacidad_peso DESC, v.id) INTO v_vehiculos
    FROM vehiculo v
    WHERE v.centro_id = p_centro_id
      AND NOT EXISTS (SELECT 1 FROM ruta r WHERE r.vehiculo_id = v.id AND r.estado <> 'Finalizada');

    SELECT array_agg(d.id ORDER BY d.id) INTO v_repartidores
    FROM repartidor d
    WHERE d.centro_id = p_centro_id
      AND NOT EXISTS (SELECT 1 FROM ruta r WHERE r.repartidor_id = d.id AND r.estado <> 'Finalizada');

    IF v_vehiculos IS NULL OR v_repartidores IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P2006', MESSAGE = 'No hay vehículos o repartidores disponibles';
    END IF;

    CREATE TEMP TABLE _pendiente ON COMMIT DROP AS
    SELECT p.id, p.peso, p.volumen, p.destino, ST_Transform(p.destino, 32719) AS punto
    FROM paquete p
    WHERE p.centro_id = p_centro_id
      AND p.estado IN ('Registrado', 'En centro', 'Reprogramado')
      AND NOT EXISTS (SELECT 1 FROM ruta_paquete rp WHERE rp.paquete_id = p.id AND rp.resultado = 'Pendiente');

    SELECT count(*) INTO v_total FROM _pendiente;
    IF v_total = 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P2007', MESSAGE = 'El centro no tiene paquetes pendientes por planificar';
    END IF;
    v_k := least(cardinality(v_vehiculos), cardinality(v_repartidores), v_total);
    v_cupo := ceil(v_total::numeric / v_k);

    -- Heavier zones get the larger vehicles.
    CREATE TEMP TABLE _zona ON COMMIT DROP AS
    WITH agrupado AS (
        SELECT peso, punto, ST_ClusterKMeans(punto, v_k) OVER () AS grupo FROM _pendiente
    ), centroide AS (
        SELECT ST_Centroid(ST_Collect(punto)) AS centro, sum(peso) AS carga FROM agrupado GROUP BY grupo
    ), numerada AS (
        SELECT row_number() OVER (ORDER BY carga DESC)::integer AS numero, centro FROM centroide
    )
    SELECT n.numero, n.centro, v.id AS vehiculo_id, v_repartidores[n.numero] AS repartidor_id,
           v.capacidad_peso AS peso_libre, v.capacidad_volumen AS volumen_libre, 0 AS paquetes
    FROM numerada n JOIN vehiculo v ON v.id = v_vehiculos[n.numero];

    ALTER TABLE _pendiente ADD COLUMN zona INTEGER;

    -- Packages with the most to lose by missing their nearest zone choose first.
    FOR v_paquete IN
        SELECT p.id, p.peso, p.volumen, p.punto
        FROM _pendiente p
        CROSS JOIN LATERAL (
            SELECT max(d.metros) - min(d.metros) AS perdida
            FROM (SELECT ST_Distance(p.punto, z.centro) AS metros FROM _zona z ORDER BY 1 LIMIT 2) d
        ) x
        ORDER BY x.perdida DESC, p.id
    LOOP
        SELECT numero INTO v_zona FROM _zona
        WHERE peso_libre >= v_paquete.peso AND volumen_libre >= v_paquete.volumen
        ORDER BY (paquetes >= v_cupo), ST_Distance(centro, v_paquete.punto), numero
        LIMIT 1;

        IF v_zona IS NOT NULL THEN
            UPDATE _pendiente SET zona = v_zona WHERE id = v_paquete.id;
            UPDATE _zona SET peso_libre = peso_libre - v_paquete.peso,
                             volumen_libre = volumen_libre - v_paquete.volumen,
                             paquetes = paquetes + 1
            WHERE numero = v_zona;
        END IF;
    END LOOP;

    p_rutas := ARRAY[]::BIGINT[];
    FOR v_parada IN SELECT * FROM _zona WHERE paquetes > 0 ORDER BY numero LOOP
        INSERT INTO ruta (centro_id, repartidor_id, vehiculo_id)
        VALUES (p_centro_id, v_parada.repartidor_id, v_parada.vehiculo_id)
        RETURNING id INTO v_ruta;
        p_rutas := p_rutas || v_ruta;

        v_actual := v_origen;
        v_puntos := ARRAY[v_origen];
        v_orden := 0;
        LOOP
            SELECT p.id, p.destino INTO v_paquete
            FROM _pendiente p
            WHERE p.zona = v_parada.numero
              AND NOT EXISTS (SELECT 1 FROM ruta_paquete rp WHERE rp.ruta_id = v_ruta AND rp.paquete_id = p.id)
            ORDER BY ST_Distance(p.destino::geography, v_actual::geography), p.id
            LIMIT 1;
            EXIT WHEN NOT FOUND;

            v_orden := v_orden + 1;
            v_actual := v_paquete.destino;
            v_puntos := v_puntos || v_paquete.destino;
            INSERT INTO ruta_paquete (ruta_id, paquete_id, orden) VALUES (v_ruta, v_paquete.id, v_orden);
            UPDATE paquete SET estado = 'En centro' WHERE id = v_paquete.id;
            INSERT INTO evento_seguimiento (paquete_id, estado, descripcion)
            VALUES (v_paquete.id, 'En centro', 'Asignado a la ruta ' || v_ruta);
        END LOOP;

        UPDATE ruta SET trayectoria = ST_MakeLine(v_puntos) WHERE id = v_ruta;
    END LOOP;

    SELECT count(*) INTO p_sin_asignar FROM _pendiente WHERE zona IS NULL;
    DROP TABLE _pendiente, _zona;
END;
$$;

-- Starts a planned route. Error P2008: the route is not planned.
CREATE PROCEDURE iniciar_ruta(IN p_ruta_id BIGINT)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE ruta SET estado = 'En reparto' WHERE id = p_ruta_id AND estado = 'Planificada';
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P2008', MESSAGE = 'La ruta no está planificada';
    END IF;

    WITH salida AS (
        UPDATE paquete p SET estado = 'En reparto'
        FROM ruta_paquete rp
        WHERE rp.ruta_id = p_ruta_id AND rp.paquete_id = p.id AND rp.resultado = 'Pendiente'
        RETURNING p.id
    )
    INSERT INTO evento_seguimiento (paquete_id, estado, descripcion)
    SELECT id, 'En reparto', 'El vehículo salió a reparto' FROM salida;
END;
$$;

-- A route ends on its own when its last delivery is closed, which frees vehicle and driver.
CREATE FUNCTION finalizar_ruta_sin_pendientes()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE ruta SET estado = 'Finalizada'
    WHERE id = NEW.ruta_id AND estado = 'En reparto'
      AND NOT EXISTS (SELECT 1 FROM ruta_paquete WHERE ruta_id = NEW.ruta_id AND resultado = 'Pendiente');
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_finalizar_ruta
AFTER UPDATE OF resultado ON ruta_paquete
FOR EACH ROW
WHEN (NEW.resultado <> 'Pendiente')
EXECUTE FUNCTION finalizar_ruta_sin_pendientes();

COMMIT;
