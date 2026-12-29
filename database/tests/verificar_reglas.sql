-- Accepted and rejected cases for the spatial rules. Everything is rolled back.
BEGIN;
DO $$
DECLARE
    v_paquete BIGINT;
    v_destino geometry(Point, 4326);
    v_cerca geometry;
    v_lejos geometry;
    v_ruta BIGINT;
BEGIN
    -- Automatic assignment: inside the coverage of a center, and outside every coverage.
    CALL crear_envio(4, 'Prueba', -70.70, -33.47, 1, 0.1, now() + INTERVAL '1 day', v_paquete);
    ASSERT (SELECT centro_id FROM paquete WHERE id = v_paquete) = 1, 'se esperaba el centro 1';
    BEGIN
        CALL crear_envio(4, 'Fuera', -71.50, -33.45, 1, 0.1, now() + INTERVAL '1 day', v_paquete);
        RAISE EXCEPTION 'se aceptó un destino sin cobertura';
    EXCEPTION WHEN SQLSTATE 'P2001' THEN NULL;
    END;

    SELECT destino INTO v_destino FROM paquete WHERE id = v_paquete;
    v_cerca := ST_Project(v_destino::geography, 50, 0)::geometry;
    v_lejos := ST_Project(v_destino::geography, 150, 0)::geometry;
    INSERT INTO ruta (centro_id, repartidor_id, vehiculo_id, estado) VALUES (1, 3, 3, 'Finalizada')
    RETURNING id INTO v_ruta;
    INSERT INTO ruta_paquete (ruta_id, paquete_id) VALUES (v_ruta, v_paquete);

    -- Proof of delivery: without GPS and at 150 m are rejected, at 50 m is accepted.
    BEGIN
        UPDATE paquete SET estado = 'Entregado' WHERE id = v_paquete;
        RAISE EXCEPTION 'se entregó sin prueba GPS';
    EXCEPTION WHEN SQLSTATE 'P2004' THEN NULL;
    END;
    BEGIN
        UPDATE ruta_paquete SET resultado = 'Entregado', fecha_resultado = now() WHERE ruta_id = v_ruta;
        RAISE EXCEPTION 'se aceptó una entrega sin posición';
    EXCEPTION WHEN SQLSTATE 'P2003' THEN NULL;
    END;
    BEGIN
        UPDATE ruta_paquete SET resultado = 'Entregado', fecha_resultado = now(), posicion_intento = v_lejos
        WHERE ruta_id = v_ruta;
        RAISE EXCEPTION 'se aceptó una entrega a 150 m';
    EXCEPTION WHEN SQLSTATE 'P2004' THEN NULL;
    END;
    UPDATE ruta_paquete SET resultado = 'Entregado', fecha_resultado = now(), posicion_intento = v_cerca
    WHERE ruta_id = v_ruta;
    UPDATE paquete SET estado = 'Entregado' WHERE id = v_paquete;
END;
$$;
ROLLBACK;
