-- Datos sintéticos para probar el contrato SQL y el realm local.
BEGIN;
INSERT INTO usuario (nombre, email, rol, keycloak_id) VALUES
    ('Despachador Demo', 'despachador@lab2.test', 'despachador', '52000000-0000-4000-8000-000000000001'),
    ('Repartidor Uno', 'repartidor1@lab2.test', 'repartidor', '52000000-0000-4000-8000-000000000002'),
    ('Repartidor Dos', 'repartidor2@lab2.test', 'repartidor', '52000000-0000-4000-8000-000000000003'),
    ('Cliente Uno', 'cliente1@lab2.test', 'cliente', '52000000-0000-4000-8000-000000000004'),
    ('Cliente Dos', 'cliente2@lab2.test', 'cliente', '52000000-0000-4000-8000-000000000005');

INSERT INTO centro_distribucion (nombre, direccion, ciudad, ubicacion, cobertura) VALUES
    ('Centro Santiago', 'Santiago Centro', 'Santiago', ST_GeomFromText('POINT(-70.665 -33.445)',4326),
     ST_GeomFromText('POLYGON((-70.73 -33.50,-70.60 -33.50,-70.60 -33.40,-70.73 -33.40,-70.73 -33.50))',4326)),
    ('Centro Oriente', 'Providencia', 'Santiago', ST_GeomFromText('POINT(-70.59 -33.43)',4326),
     ST_GeomFromText('POLYGON((-70.62 -33.47,-70.54 -33.47,-70.54 -33.39,-70.62 -33.39,-70.62 -33.47))',4326));

INSERT INTO repartidor (usuario_id, centro_id) VALUES (2, 1), (3, 2);
INSERT INTO vehiculo (patente, capacidad_peso, capacidad_volumen, centro_id) VALUES
    ('DEMO-01', 500, 10, 1), ('DEMO-02', 500, 10, 2);

CALL crear_envio(4, 'Destino de prueba A', -70.660, -33.451, 2, 0.2, CURRENT_TIMESTAMP + INTERVAL '2 days', NULL);
CALL crear_envio(4, 'Destino de prueba B', -70.675, -33.439, 4, 0.4, CURRENT_TIMESTAMP + INTERVAL '2 days', NULL);
CALL crear_envio(5, 'Destino de prueba C', -70.585, -33.435, 3, 0.3, CURRENT_TIMESTAMP + INTERVAL '2 days', NULL);

INSERT INTO ruta (centro_id, repartidor_id, vehiculo_id, estado, trayectoria) VALUES
    (1, 1, 1, 'En reparto', ST_GeomFromText('LINESTRING(-70.665 -33.445,-70.660 -33.451,-70.675 -33.439)',4326)),
    (2, 2, 2, 'Planificada', ST_GeomFromText('LINESTRING(-70.590 -33.430,-70.585 -33.435)',4326));

INSERT INTO ruta_paquete (ruta_id, paquete_id) VALUES (1, 1), (1, 2), (2, 3);
UPDATE paquete SET estado = 'En reparto' WHERE id IN (1, 2);
INSERT INTO evento_seguimiento (paquete_id, estado, descripcion) VALUES
    (1, 'En reparto', 'Asignado a la ruta de prueba'), (2, 'En reparto', 'Asignado a la ruta de prueba');
UPDATE ruta_paquete SET orden = paquete_id;

INSERT INTO posicion_vehiculo (ruta_id, posicion) VALUES
    (1, ST_GeomFromText('POINT(-70.667 -33.446)',4326)),
    (1, ST_GeomFromText('POINT(-70.664 -33.447)',4326));

-- Two more free drivers and vehicles at Centro Santiago, so route planning has something to split.
INSERT INTO usuario (nombre, email, rol, keycloak_id) VALUES
    ('Repartidor Tres', 'repartidor3@lab2.test', 'repartidor', '52000000-0000-4000-8000-000000000006'),
    ('Repartidor Cuatro', 'repartidor4@lab2.test', 'repartidor', '52000000-0000-4000-8000-000000000007');
INSERT INTO repartidor (usuario_id, centro_id) VALUES (6, 1), (7, 1);
INSERT INTO vehiculo (patente, capacidad_peso, capacidad_volumen, centro_id) VALUES
    ('DEMO-03', 500, 10, 1), ('DEMO-04', 300, 6, 1);

-- History of failed attempts, with a different amount per comuna (ids 1 to 12 of this block).
DO $$
DECLARE
    v_dato RECORD;
    v_paquete BIGINT;
    v_ruta BIGINT;
    v_destino geometry(Point, 4326);
BEGIN
    INSERT INTO ruta (centro_id, repartidor_id, vehiculo_id, estado, fecha)
    VALUES (1, 3, 3, 'Finalizada', CURRENT_TIMESTAMP - INTERVAL '1 day')
    RETURNING id INTO v_ruta;

    FOR v_dato IN
        SELECT * FROM (VALUES
            (-70.695, -33.462), (-70.697, -33.458), (-70.690, -33.465), (-70.700, -33.455), -- Estación Central
            (-70.655, -33.448), (-70.650, -33.455), (-70.662, -33.441),                     -- Santiago
            (-70.645, -33.412), (-70.640, -33.408),                                         -- Recoleta
            (-70.698, -33.430), (-70.702, -33.426),                                         -- Quinta Normal
            (-70.650, -33.492)                                                              -- San Miguel
        ) AS d(longitud, latitud)
    LOOP
        CALL crear_envio(4, 'Destino histórico', v_dato.longitud, v_dato.latitud, 2, 0.1,
                         CURRENT_TIMESTAMP + INTERVAL '3 days', v_paquete);
        SELECT destino INTO v_destino FROM paquete WHERE id = v_paquete;
        INSERT INTO ruta_paquete (ruta_id, paquete_id, resultado, fecha_resultado, posicion_intento, motivo_fallo)
        VALUES (v_ruta, v_paquete, 'Fallido', CURRENT_TIMESTAMP - INTERVAL '1 day', v_destino, 'Domicilio sin moradores');
        UPDATE paquete SET estado = 'Reprogramado' WHERE id = v_paquete;
        INSERT INTO evento_seguimiento (paquete_id, estado, descripcion)
        VALUES (v_paquete, 'Reprogramado', 'Intento de entrega fallido: Domicilio sin moradores');
    END LOOP;
END;
$$;
COMMIT;
