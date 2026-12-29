-- Reglas del Laboratorio 2 sobre una base recién instalada. No deja datos (ROLLBACK).
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
    cli INT; ctr INT; pid INT; rid INT; rutas INT[]; fuera INT;
    destino geometry := ST_SetSRID(ST_MakePoint(-70.65, -33.45), 4326);
BEGIN
    SELECT id INTO cli FROM usuario WHERE email = 'cliente1@grupo5.cl';
    SELECT id INTO ctr FROM centro_distribucion WHERE nombre = 'CD Santiago G5';

    CALL crear_envio(cli, 1, 0.1, 'Prueba', destino, (now() + interval '1 day')::timestamp, pid);
    IF (SELECT centro_id FROM paquete WHERE id = pid) <> ctr THEN RAISE EXCEPTION 'F1: centro incorrecto'; END IF;
    BEGIN
        CALL crear_envio(cli, 1, 0.1, 'Lejos', ST_SetSRID(ST_MakePoint(-70.0, -33.0), 4326), now()::timestamp, fuera);
        RAISE EXCEPTION 'F1: se aceptó un destino sin cobertura';
    EXCEPTION WHEN sqlstate 'P2001' THEN NULL;
    END;

    CALL planificar_rutas(ctr, rutas, fuera);
    IF cardinality(rutas) < 2 OR fuera <> 0 THEN RAISE EXCEPTION 'F3: rutas %, sin asignar %', rutas, fuera; END IF;
    IF EXISTS (SELECT 1 FROM ruta WHERE id = ANY (rutas) AND trazado IS NULL) THEN RAISE EXCEPTION 'F3: sin trazado'; END IF;
    IF (SELECT max(n) - min(n) FROM (SELECT count(*) n FROM ruta_paquete WHERE ruta_id = ANY (rutas) GROUP BY ruta_id) t) > 1
    THEN RAISE EXCEPTION 'F3: rutas desequilibradas'; END IF;
    SELECT ruta_id INTO rid FROM ruta_paquete WHERE paquete_id = pid AND resultado = 'Pendiente';

    BEGIN
        CALL registrar_entrega_exitosa(pid, rid, NULL);
        RAISE EXCEPTION 'F2: se entregó sin GPS';
    EXCEPTION WHEN sqlstate 'P2002' THEN NULL;
    END;
    BEGIN -- ~150 m al norte
        CALL registrar_entrega_exitosa(pid, rid, ST_Translate(destino, 0, 0.00135));
        RAISE EXCEPTION 'F2: se entregó a más de 100 m';
    EXCEPTION WHEN sqlstate 'P2004' THEN NULL;
    END;
    CALL registrar_entrega_exitosa(pid, rid, ST_Translate(destino, 0, 0.00045)); -- ~50 m

    REFRESH MATERIALIZED VIEW mv_entregas_fallidas_comuna;
    IF (SELECT sum(fallidas) FROM mv_entregas_fallidas_comuna)
       <> (SELECT count(*) FROM ruta_paquete WHERE resultado = 'Fallido') THEN
        RAISE EXCEPTION 'F5: el total por comuna no coincide con los intentos fallidos';
    END IF;
END $$;
ROLLBACK;
\echo Pruebas de reglas Lab 2 aprobadas
