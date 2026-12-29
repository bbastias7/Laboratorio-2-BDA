-- Prueba sobre la base de desarrollo con las comunas y recursos de demostración.
-- Los IDs negativos evitan consumir las secuencias de la aplicación.
BEGIN;
REFRESH MATERIALIZED VIEW entregas_fallidas_por_comuna;
CREATE TEMP TABLE antes AS SELECT * FROM entregas_fallidas_por_comuna;

INSERT INTO ruta (id, centro_id, repartidor_id, vehiculo_id, estado)
SELECT id, 1, 1, 1, 'Finalizada' FROM generate_series(-5, -1) AS id;

INSERT INTO paquete (id, cliente_id, centro_id, direccion_destino, destino, peso, volumen, fecha_compromiso)
VALUES (-1, 4, 1, 'Prueba de reintentos', ST_SetSRID(ST_MakePoint(-70.66, -33.45), 4326), 1, 1, now());

-- Dos fallos en Santiago, uno en Ñuñoa y uno fuera de todas las comunas.
INSERT INTO ruta_paquete (ruta_id, paquete_id, resultado, fecha_resultado, motivo_fallo, posicion_intento)
SELECT ruta_id, -1, 'Fallido', now(), 'Ausente', ST_SetSRID(ST_MakePoint(longitud, -33.45), 4326)
FROM (VALUES (-1, -70.655), (-2, -70.660), (-3, -70.610), (-4, -71.000)) AS datos(ruta_id, longitud);

INSERT INTO ruta_paquete (ruta_id, paquete_id, resultado, fecha_resultado, posicion_intento)
SELECT -5, id, 'Entregado', now(), destino FROM paquete WHERE id = -1;
UPDATE paquete SET estado = 'Entregado' WHERE id = -1;

DO $$
BEGIN
    IF (SELECT sum(intentos_fallidos) FROM entregas_fallidas_por_comuna)
       IS DISTINCT FROM (SELECT sum(intentos_fallidos) FROM antes) THEN
        RAISE EXCEPTION 'El reporte cambió antes del refresco';
    END IF;
END;
$$;

REFRESH MATERIALIZED VIEW entregas_fallidas_por_comuna;
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM (VALUES ('Santiago', 2), ('Ñuñoa', 1), (NULL, 1)) AS esperado(nombre, incremento)
        LEFT JOIN antes a ON a.nombre IS NOT DISTINCT FROM esperado.nombre
        LEFT JOIN entregas_fallidas_por_comuna f ON f.nombre IS NOT DISTINCT FROM esperado.nombre
        WHERE (f.intentos_fallidos - a.intentos_fallidos) IS DISTINCT FROM esperado.incremento
    ) THEN
        RAISE EXCEPTION 'Se esperaban dos fallos en Santiago, uno en Ñuñoa y uno sin comuna';
    END IF;
    IF (SELECT sum(intentos_fallidos) FROM entregas_fallidas_por_comuna)
       IS DISTINCT FROM (SELECT count(*) FROM ruta_paquete WHERE resultado = 'Fallido') THEN
        RAISE EXCEPTION 'El total del reporte no coincide con los intentos fallidos';
    END IF;
END;
$$;
ROLLBACK;
