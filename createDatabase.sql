-- Instalación completa equivalente a database/01..07. Usar una base vacía.
BEGIN;

-- 01-dbCreate.sql
-- Esquema del grupo 5. Ejecutar en una base vacía; no elimina datos existentes.
-- Lab 2: requiere PostGIS. Todas las geometrías usan SRID 4326 (lng, lat); metros con ::geography.
-- Idempotente: las imágenes postgis/* ya crean la extensión al inicializar la base.
CREATE EXTENSION IF NOT EXISTS postgis;

CREATE TABLE usuario (
    id SERIAL PRIMARY KEY,
    nombre VARCHAR(64) NOT NULL,
    email VARCHAR(128) UNIQUE NOT NULL,
    rol VARCHAR(16) NOT NULL CHECK (rol IN ('cliente','repartidor','despachador')),
    keycloak_id VARCHAR(128) UNIQUE NOT NULL
);


CREATE TABLE centro_distribucion (
    id SERIAL PRIMARY KEY,
    nombre VARCHAR(64) NOT NULL,
    direccion VARCHAR(128) NOT NULL,
    ciudad VARCHAR(64) NOT NULL,
    -- Nullable: el CRUD de Lab 1 crea centros sin ubicación; el seed los completa.
    ubicacion geometry(Point, 4326),
    cobertura geometry(MultiPolygon, 4326)
);


CREATE TABLE repartidor (
    id SERIAL PRIMARY KEY,
    usuario_id INT UNIQUE NOT NULL,
    centro_id INT NOT NULL,
    CONSTRAINT fk_repartidor_usuario FOREIGN KEY (usuario_id) REFERENCES usuario(id),
    CONSTRAINT fk_repartidor_centro FOREIGN KEY (centro_id) REFERENCES centro_distribucion(id)
);


CREATE TABLE vehiculo (
    id SERIAL PRIMARY KEY,
    patente VARCHAR(16) UNIQUE NOT NULL,
    capacidad_peso NUMERIC(10,2) NOT NULL,
    capacidad_volumen NUMERIC(10,2) NOT NULL,
    centro_id INT NOT NULL,
    CONSTRAINT ck_vehiculo_capacidad_peso CHECK (capacidad_peso > 0),
    CONSTRAINT ck_vehiculo_capacidad_volumen CHECK (capacidad_volumen > 0),
    CONSTRAINT fk_vehiculo_centro FOREIGN KEY (centro_id) REFERENCES centro_distribucion(id)
);


CREATE TABLE paquete (
    id SERIAL PRIMARY KEY,
    codigo VARCHAR(64) NOT NULL UNIQUE DEFAULT ('G5-' || replace(gen_random_uuid()::text, '-', '')),
    estado VARCHAR(32) NOT NULL DEFAULT 'Registrado' CHECK (estado IN ('Registrado','En centro','En reparto','Entregado','Reprogramado','Devuelto a origen')),
    peso NUMERIC(10, 2) NOT NULL,
    volumen NUMERIC(10, 2) NOT NULL,
    direccion_destino VARCHAR(255) NOT NULL,
    intentos INT NOT NULL DEFAULT 0,
    fecha_compromiso TIMESTAMP NOT NULL,
    fecha_reprogramada TIMESTAMP,
    despachado_at TIMESTAMP,
    entregado_at TIMESTAMP,
    cliente_id INT NOT NULL,
    centro_id INT NOT NULL, -- centro de origen del paquete
    -- Nullable: Lab 1 crea paquetes sin coordenadas y el retorno a origen se crea en un procedimiento.
    ubicacion_destino geometry(Point, 4326),
    ubicacion_entrega geometry(Point, 4326), -- punto real de entrega (nullable)
    paquete_origen_id INT,
    CONSTRAINT ck_paquete_peso CHECK (peso > 0),
    CONSTRAINT ck_paquete_volumen CHECK (volumen > 0),
    CONSTRAINT ck_paquete_intentos CHECK (intentos >= 0),
    CONSTRAINT ck_paquete_no_auto_origen CHECK (paquete_origen_id IS DISTINCT FROM id),
    CONSTRAINT fk_paquete_cliente FOREIGN KEY (cliente_id) REFERENCES usuario(id),
    CONSTRAINT fk_paquete_centro FOREIGN KEY (centro_id) REFERENCES centro_distribucion(id),
    CONSTRAINT fk_paquete_origen FOREIGN KEY (paquete_origen_id) REFERENCES paquete(id) ON DELETE RESTRICT
);


CREATE TABLE ruta (
    id SERIAL PRIMARY KEY,
    centro_id INT NOT NULL, -- centro de origen de la ruta
    repartidor_id INT NOT NULL,
    vehiculo_id INT NOT NULL,
    fecha TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    trazado geometry(LineString, 4326), -- recorrido real o planificado (nullable)
    CONSTRAINT fk_ruta_centro FOREIGN KEY (centro_id) REFERENCES centro_distribucion(id),
    CONSTRAINT fk_ruta_repartidor FOREIGN KEY (repartidor_id) REFERENCES repartidor(id),
    CONSTRAINT fk_ruta_vehiculo FOREIGN KEY (vehiculo_id) REFERENCES vehiculo(id)
);


CREATE TABLE evento_seguimiento (
    id SERIAL PRIMARY KEY,
    paquete_id INT NOT NULL,
    estado VARCHAR(32) NOT NULL,
    descripcion VARCHAR(255) NOT NULL,
    fecha TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_evento_paquete FOREIGN KEY (paquete_id) REFERENCES paquete(id)
);


CREATE TABLE auditoria_direccion (
    id SERIAL PRIMARY KEY,
    paquete_id INT NOT NULL,
    direccion_anterior VARCHAR(255) NOT NULL,
    direccion_nueva VARCHAR(255) NOT NULL,
    usuario_id INT,
    fecha TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_auditoria_paquete FOREIGN KEY (paquete_id) REFERENCES paquete(id),
    CONSTRAINT fk_auditoria_usuario FOREIGN KEY (usuario_id) REFERENCES usuario(id)
);


CREATE TABLE ruta_paquete (
    ruta_id INT NOT NULL,
    paquete_id INT NOT NULL,
    resultado VARCHAR(32) NOT NULL DEFAULT 'Pendiente' CHECK (resultado IN ('Pendiente','Entregado','Fallido')),
    fecha_resultado TIMESTAMP,
    CONSTRAINT ck_ruta_paquete_resultado_fecha CHECK (
        (resultado = 'Pendiente' AND fecha_resultado IS NULL)
        OR (resultado <> 'Pendiente' AND fecha_resultado IS NOT NULL)
    ),
    CONSTRAINT pk_ruta_paquete PRIMARY KEY (ruta_id, paquete_id),
    CONSTRAINT fk_ruta_paquete_ruta FOREIGN KEY (ruta_id) REFERENCES ruta(id) ON DELETE RESTRICT,
    CONSTRAINT fk_ruta_paquete_paquete FOREIGN KEY (paquete_id) REFERENCES paquete(id) ON DELETE RESTRICT
);

-- Conserva rutas anteriores, pero solo permite una asignacion activa por paquete.
CREATE UNIQUE INDEX uq_ruta_paquete_pendiente
    ON ruta_paquete (paquete_id)
    WHERE resultado = 'Pendiente';

-- Lab 2: tablas espaciales.
-- Polígonos oficiales de la BCN, cargados en 06-comunas.sql.
CREATE TABLE comuna (
    id SERIAL PRIMARY KEY,
    nombre VARCHAR(64) NOT NULL UNIQUE,
    geom geometry(MultiPolygon, 4326) NOT NULL
);

-- Historial de posiciones GPS de los vehículos.
CREATE TABLE posicion_vehiculo (
    id BIGSERIAL PRIMARY KEY,
    vehiculo_id INT NOT NULL,
    ubicacion geometry(Point, 4326) NOT NULL,
    registrada_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_posicion_vehiculo FOREIGN KEY (vehiculo_id) REFERENCES vehiculo(id)
);
CREATE INDEX idx_posicion_vehiculo_reciente ON posicion_vehiculo(vehiculo_id, registrada_at DESC);

-- Un índice GIST por cada columna espacial.
CREATE INDEX idx_centro_distribucion_ubicacion_gist ON centro_distribucion USING GIST (ubicacion);
CREATE INDEX idx_centro_distribucion_cobertura_gist ON centro_distribucion USING GIST (cobertura);
CREATE INDEX idx_paquete_ubicacion_destino_gist ON paquete USING GIST (ubicacion_destino);
CREATE INDEX idx_paquete_ubicacion_entrega_gist ON paquete USING GIST (ubicacion_entrega);
CREATE INDEX idx_ruta_trazado_gist ON ruta USING GIST (trazado);
CREATE INDEX idx_comuna_geom_gist ON comuna USING GIST (geom);
CREATE INDEX idx_posicion_vehiculo_ubicacion_gist ON posicion_vehiculo USING GIST (ubicacion);

CREATE INDEX idx_paquete_estado ON paquete(estado);
-- El rastreo busca solo por igualdad (codigo = ?), por lo que un índice HASH es suficiente.
CREATE INDEX idx_paquete_codigo ON paquete USING HASH (codigo);
CREATE INDEX idx_evento_seguimiento_paquete_fecha ON evento_seguimiento(paquete_id,fecha,id);


-- 02-materialViews.sql
-- Una sola vista materializada: datos por centro y repartidor.
-- paquete_ids permite contar envíos distintos al agregar por centro.
CREATE MATERIALIZED VIEW mv_rendimiento_entregas AS
SELECT r.centro_id, c.nombre AS centro_nombre, r.repartidor_id, u.nombre AS repartidor_nombre,
 count(*) FILTER(WHERE rp.resultado='Entregado')::integer AS entregas_totales,
 count(*) FILTER(WHERE rp.resultado='Entregado' AND rp.fecha_resultado<=p.fecha_compromiso)::integer AS entregas_a_tiempo,
 count(*)::integer AS intentos_totales,
 count(DISTINCT p.id)::integer AS paquetes_atendidos,
 array_agg(DISTINCT p.id) AS paquete_ids,
 round(100.0*count(*) FILTER(WHERE rp.resultado='Entregado' AND rp.fecha_resultado<=p.fecha_compromiso)
       /nullif(count(*) FILTER(WHERE rp.resultado='Entregado'),0),2) AS pct_a_tiempo,
 round(count(*)::numeric/nullif(count(DISTINCT p.id),0),2) AS intentos_promedio
FROM ruta_paquete rp JOIN ruta r ON r.id=rp.ruta_id
JOIN paquete p ON p.id=rp.paquete_id
JOIN centro_distribucion c ON c.id=r.centro_id
JOIN repartidor rep ON rep.id=r.repartidor_id JOIN usuario u ON u.id=rep.usuario_id
WHERE rp.resultado IN ('Entregado','Fallido')
GROUP BY r.centro_id,c.nombre,r.repartidor_id,u.nombre;


-- (centro_id, repartidor_id) es la clave del GROUP BY; el índice único permite REFRESH ... CONCURRENTLY.
CREATE UNIQUE INDEX idx_mv_rendimiento_centro_repartidor
    ON mv_rendimiento_entregas(centro_id, repartidor_id);

-- Refresca la vista sin bloquear lecturas. Requiere la vista ya poblada (se crea con datos).
CREATE OR REPLACE FUNCTION refrescar_mv_rendimiento() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY mv_rendimiento_entregas;
END $$;

-- Refresco diario opcional dentro de la base (requiere la extensión pg_cron, no instalada por defecto):
-- CREATE EXTENSION IF NOT EXISTS pg_cron;
-- SELECT cron.schedule('refrescar-mv-rendimiento', '0 2 * * *', 'SELECT refrescar_mv_rendimiento()');
-- La aplicación Spring ejecuta el mismo refresco diario con @Scheduled.

-- 03-storedProced.sql
-- SP1: create a route and assign packages atomically. Any failure (including the
-- capacity trigger) rolls back the route, assignments, state changes and events.
-- Call: CALL asignar_ruta(centro, repartidor, vehiculo, fecha, ARRAY[ids], NULL);
-- The new route id comes back in the INOUT parameter p_ruta_id.
CREATE OR REPLACE PROCEDURE asignar_ruta(
    p_centro_id INT, p_repartidor_id INT, p_vehiculo_id INT, p_fecha TIMESTAMP,
    p_paquetes INT[], INOUT p_ruta_id INT DEFAULT NULL)
AS $$
DECLARE
    v_ref_centro INT;
    v_bad INT[];
BEGIN
    IF p_paquetes IS NULL OR cardinality(p_paquetes) = 0 THEN
        RAISE EXCEPTION 'At least one package is required' USING ERRCODE = '23514';
    END IF;
    IF array_position(p_paquetes, NULL) IS NOT NULL THEN
        RAISE EXCEPTION 'Package list contains NULL' USING ERRCODE = '23514';
    END IF;
    IF cardinality(p_paquetes) <> (SELECT count(DISTINCT x) FROM unnest(p_paquetes) AS x) THEN
        RAISE EXCEPTION 'Package list contains duplicate ids' USING ERRCODE = '23514';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM centro_distribucion WHERE id = p_centro_id) THEN
        RAISE EXCEPTION 'Center % not found', p_centro_id USING ERRCODE = 'P0002';
    END IF;

    SELECT centro_id INTO v_ref_centro FROM repartidor WHERE id = p_repartidor_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Courier % not found', p_repartidor_id USING ERRCODE = 'P0002';
    END IF;
    IF v_ref_centro <> p_centro_id THEN
        RAISE EXCEPTION 'Courier % does not belong to center %', p_repartidor_id, p_centro_id
            USING ERRCODE = '23514';
    END IF;

    SELECT centro_id INTO v_ref_centro FROM vehiculo WHERE id = p_vehiculo_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vehicle % not found', p_vehiculo_id USING ERRCODE = 'P0002';
    END IF;
    IF v_ref_centro <> p_centro_id THEN
        RAISE EXCEPTION 'Vehicle % does not belong to center %', p_vehiculo_id, p_centro_id
            USING ERRCODE = '23514';
    END IF;

    SELECT array_agg(x) INTO v_bad FROM unnest(p_paquetes) AS x
     WHERE NOT EXISTS (SELECT 1 FROM paquete WHERE id = x);
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Packages not found: %', v_bad USING ERRCODE = 'P0002';
    END IF;

    -- Lock in id order so concurrent assignments of the same package serialize.
    PERFORM 1 FROM paquete WHERE id = ANY (p_paquetes) ORDER BY id FOR UPDATE;

    SELECT array_agg(id) INTO v_bad FROM paquete
     WHERE id = ANY (p_paquetes) AND (estado NOT IN ('Registrado', 'En centro', 'Reprogramado') OR centro_id <> p_centro_id OR fecha_compromiso IS NULL);
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Packages not assignable in their current state: %', v_bad
            USING ERRCODE = '23514';
    END IF;

    SELECT array_agg(DISTINCT paquete_id) INTO v_bad FROM ruta_paquete
     WHERE paquete_id = ANY (p_paquetes) AND resultado = 'Pendiente';
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'Packages already pending on a route: %', v_bad USING ERRCODE = '23514';
    END IF;

    INSERT INTO ruta (centro_id, repartidor_id, vehiculo_id, fecha)
    VALUES (p_centro_id, p_repartidor_id, p_vehiculo_id, COALESCE(p_fecha, now()))
    RETURNING id INTO p_ruta_id;

    -- The capacity trigger fires per row and aborts the whole call when exceeded.
    INSERT INTO ruta_paquete (ruta_id, paquete_id)
    SELECT p_ruta_id, x FROM unnest(p_paquetes) WITH ORDINALITY AS t(x, n) ORDER BY n;

    UPDATE paquete
       SET estado = 'En reparto', fecha_reprogramada = NULL, despachado_at = COALESCE(despachado_at, now())
     WHERE id = ANY (p_paquetes);

    INSERT INTO evento_seguimiento (paquete_id, estado, descripcion, fecha)
    SELECT x, 'En reparto', 'Asignado a la ruta ' || p_ruta_id,
           clock_timestamp()
      FROM unnest(p_paquetes) AS x;
END;
$$ LANGUAGE plpgsql;

-- SP2: record a failed delivery attempt on a pending route assignment.
-- Rule: more than 3 failed attempts (intentos > 3) returns the package to origin
-- and creates a linked return package at the fourth failure.
-- fecha_compromiso is never modified.
CREATE OR REPLACE PROCEDURE registrar_entrega_fallida(
    p_paquete_id INT, p_ruta_id INT, p_motivo VARCHAR DEFAULT NULL)
AS $$
DECLARE
    v_resultado VARCHAR;
    v_pkg paquete%ROWTYPE;
    v_centro_dir VARCHAR;
    v_nuevo_id INT;
    v_motivo TEXT;
BEGIN
    PERFORM 1 FROM paquete WHERE id = p_paquete_id FOR UPDATE;
    SELECT resultado INTO v_resultado FROM ruta_paquete
     WHERE ruta_id = p_ruta_id AND paquete_id = p_paquete_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Package % is not assigned to route %', p_paquete_id, p_ruta_id
            USING ERRCODE = 'P0002';
    END IF;
    IF v_resultado <> 'Pendiente' THEN
        RAISE EXCEPTION 'Assignment of package % on route % is already %',
            p_paquete_id, p_ruta_id, v_resultado USING ERRCODE = '23514';
    END IF;

    SELECT * INTO v_pkg FROM paquete WHERE id = p_paquete_id FOR UPDATE;
    v_motivo := left(COALESCE(NULLIF(trim(p_motivo), ''), 'sin motivo informado'), 100);

    UPDATE ruta_paquete SET resultado = 'Fallido', fecha_resultado = now()
     WHERE ruta_id = p_ruta_id AND paquete_id = p_paquete_id;

    v_pkg.intentos := v_pkg.intentos + 1;

    IF v_pkg.intentos > 3 THEN
        UPDATE paquete SET intentos = v_pkg.intentos, estado = 'Devuelto a origen', fecha_reprogramada = NULL
         WHERE id = p_paquete_id;
        INSERT INTO evento_seguimiento (paquete_id, estado, descripcion, fecha)
        VALUES (p_paquete_id, 'Devuelto a origen',
                'Intento fallido ' || v_pkg.intentos || ' (' || v_motivo
                || '); se superaron 3 intentos, devuelto a origen', clock_timestamp());

        SELECT direccion INTO v_centro_dir FROM centro_distribucion WHERE id = v_pkg.centro_id;
        INSERT INTO paquete (estado, peso, volumen, direccion_destino, fecha_compromiso,
                             cliente_id, centro_id, paquete_origen_id)
        VALUES ('Registrado', v_pkg.peso, v_pkg.volumen, v_centro_dir, now() + interval '3 days',
                v_pkg.cliente_id, v_pkg.centro_id, p_paquete_id)
        RETURNING id INTO v_nuevo_id;
        INSERT INTO evento_seguimiento (paquete_id, estado, descripcion, fecha)
        VALUES (v_nuevo_id, 'Registrado',
                'Paquete de devolucion del envio ' || v_pkg.codigo, clock_timestamp());
    ELSE
        UPDATE paquete SET intentos = v_pkg.intentos, estado = 'Reprogramado', fecha_reprogramada = now() + interval '1 day'
         WHERE id = p_paquete_id;
        INSERT INTO evento_seguimiento (paquete_id, estado, descripcion, fecha)
        VALUES (p_paquete_id, 'Reprogramado',
                'Intento fallido ' || v_pkg.intentos || ' (' || v_motivo || '); reprogramado',
                clock_timestamp());
    END IF;
END;
$$ LANGUAGE plpgsql;

-- Extra procedure used by the API: mark a pending assignment as delivered.
CREATE OR REPLACE PROCEDURE registrar_entrega_exitosa(p_paquete_id INT, p_ruta_id INT)
AS $$
DECLARE
    v_resultado VARCHAR;
BEGIN
    PERFORM 1 FROM paquete WHERE id = p_paquete_id FOR UPDATE;
    SELECT resultado INTO v_resultado FROM ruta_paquete
     WHERE ruta_id = p_ruta_id AND paquete_id = p_paquete_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Package % is not assigned to route %', p_paquete_id, p_ruta_id
            USING ERRCODE = 'P0002';
    END IF;
    IF v_resultado <> 'Pendiente' THEN
        RAISE EXCEPTION 'Assignment of package % on route % is already %',
            p_paquete_id, p_ruta_id, v_resultado USING ERRCODE = '23514';
    END IF;

    UPDATE ruta_paquete SET resultado = 'Entregado', fecha_resultado = now()
     WHERE ruta_id = p_ruta_id AND paquete_id = p_paquete_id;
    UPDATE paquete SET estado = 'Entregado', entregado_at = now() WHERE id = p_paquete_id;
    INSERT INTO evento_seguimiento (paquete_id, estado, descripcion, fecha)
    VALUES (p_paquete_id, 'Entregado', 'Entregado al destinatario', clock_timestamp());
END;
$$ LANGUAGE plpgsql;


-- CRUD de asignaciones: conserva estado y eventos en una sola operación.
CREATE OR REPLACE PROCEDURE agregar_paquete_ruta(p_ruta integer,p_paquete integer)
LANGUAGE plpgsql AS $$
BEGIN
 PERFORM 1 FROM paquete WHERE id=p_paquete FOR UPDATE;
 PERFORM 1 FROM ruta WHERE id=p_ruta FOR UPDATE;
 INSERT INTO ruta_paquete(ruta_id,paquete_id) VALUES(p_ruta,p_paquete);
 UPDATE paquete SET estado='En reparto',despachado_at=coalesce(despachado_at,now()),fecha_reprogramada=NULL WHERE id=p_paquete;
 INSERT INTO evento_seguimiento(paquete_id,estado,descripcion) VALUES(p_paquete,'En reparto','Asignado a ruta '||p_ruta);
END $$;
CREATE OR REPLACE PROCEDURE quitar_paquete_ruta(p_ruta integer,p_paquete integer)
LANGUAGE plpgsql AS $$
BEGIN
 PERFORM 1 FROM paquete WHERE id=p_paquete FOR UPDATE;
 PERFORM 1 FROM ruta WHERE id=p_ruta FOR UPDATE;
 DELETE FROM ruta_paquete WHERE ruta_id=p_ruta AND paquete_id=p_paquete;
 IF NOT FOUND THEN RAISE EXCEPTION 'Asignación inexistente' USING ERRCODE='P0002'; END IF;
 UPDATE paquete SET estado='En centro' WHERE id=p_paquete;
 INSERT INTO evento_seguimiento(paquete_id,estado,descripcion) VALUES(p_paquete,'En centro','Retirado de ruta '||p_ruta);
END $$;



-- 04-triggers.sql
CREATE OR REPLACE FUNCTION check_route_capacity() RETURNS TRIGGER AS $$
DECLARE
    max_weight NUMERIC;
    max_volume NUMERIC;
    total_weight NUMERIC;
    total_volume NUMERIC;
BEGIN
    SELECT v.capacidad_peso, v.capacidad_volumen
      INTO max_weight, max_volume
      FROM ruta r JOIN vehiculo v ON v.id = r.vehiculo_id
     WHERE r.id = NEW.ruta_id
     FOR UPDATE OF r, v;

    -- The foreign key reports an unknown route; avoid a misleading capacity error.
    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    SELECT COALESCE(sum(p.peso), 0), COALESCE(sum(p.volumen), 0)
      INTO total_weight, total_volume
      FROM ruta_paquete rp JOIN paquete p ON p.id = rp.paquete_id
     WHERE rp.ruta_id = NEW.ruta_id;

    SELECT total_weight + p.peso, total_volume + p.volumen
      INTO total_weight, total_volume
      FROM paquete p WHERE p.id = NEW.paquete_id;

    -- The foreign key reports an unknown package.
    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    IF total_weight > max_weight OR total_volume > max_volume THEN
        RAISE EXCEPTION 'Route % exceeds vehicle capacity (weight % / %, volume % / %)',
            NEW.ruta_id, total_weight, max_weight, total_volume, max_volume
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS route_capacity_before_insert ON ruta_paquete;
CREATE TRIGGER route_capacity_before_insert
BEFORE INSERT ON ruta_paquete
FOR EACH ROW EXECUTE FUNCTION check_route_capacity();

CREATE OR REPLACE FUNCTION audit_destination_change() RETURNS TRIGGER AS $$
DECLARE actor integer;
BEGIN
    -- A delivered or returned package has no destination left to change.
    IF OLD.estado IN ('Entregado', 'Devuelto a origen')
       AND NEW.direccion_destino IS DISTINCT FROM OLD.direccion_destino THEN
        RAISE EXCEPTION 'No se puede cambiar el destino de un paquete en estado final'
            USING ERRCODE='23514';
    END IF;
    IF OLD.despachado_at IS NOT NULL
       AND NEW.direccion_destino IS DISTINCT FROM OLD.direccion_destino THEN
        actor := NULLIF(current_setting('app.user_id',true), '')::integer;
        IF actor IS NULL THEN
            RAISE EXCEPTION 'Usuario responsable requerido' USING ERRCODE='23514';
        END IF;
        INSERT INTO auditoria_direccion
            (paquete_id, direccion_anterior, direccion_nueva, usuario_id, fecha)
        VALUES (OLD.id, OLD.direccion_destino, NEW.direccion_destino,
                actor, now());
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS destination_audit_before_update ON paquete;
CREATE TRIGGER destination_audit_before_update
BEFORE UPDATE OF direccion_destino ON paquete
FOR EACH ROW EXECUTE FUNCTION audit_destination_change();

-- The audit log is append-only: rows are only created by audit_destination_change.
CREATE OR REPLACE FUNCTION proteger_auditoria() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'La auditoría de direcciones es inmutable' USING ERRCODE='23514';
END $$;
DROP TRIGGER IF EXISTS auditoria_inmutable ON auditoria_direccion;
CREATE TRIGGER auditoria_inmutable BEFORE UPDATE OR DELETE ON auditoria_direccion
FOR EACH ROW EXECUTE FUNCTION proteger_auditoria();


CREATE OR REPLACE FUNCTION validar_perfiles() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_TABLE_NAME='repartidor' THEN
  IF NOT EXISTS(SELECT 1 FROM usuario WHERE id=NEW.usuario_id AND rol='repartidor') THEN
   RAISE EXCEPTION 'El usuario debe tener rol repartidor' USING ERRCODE='23514';
  END IF;
  IF TG_OP='UPDATE' AND (NEW.usuario_id,NEW.centro_id) IS DISTINCT FROM (OLD.usuario_id,OLD.centro_id)
    AND EXISTS(SELECT 1 FROM ruta WHERE repartidor_id=OLD.id) THEN
   RAISE EXCEPTION 'No se puede reasignar un repartidor con rutas históricas' USING ERRCODE='23514';
  END IF;
 ELSE
  IF NEW.rol IS DISTINCT FROM OLD.rol AND (
    EXISTS(SELECT 1 FROM repartidor WHERE usuario_id=OLD.id) OR
    EXISTS(SELECT 1 FROM paquete WHERE cliente_id=OLD.id)) THEN
   RAISE EXCEPTION 'El rol está vinculado a operaciones existentes' USING ERRCODE='23514';
  END IF;
  IF NEW.keycloak_id IS DISTINCT FROM OLD.keycloak_id THEN
   RAISE EXCEPTION 'La identidad de un perfil es inmutable' USING ERRCODE='23514';
  END IF;
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS perfil_repartidor ON repartidor;
CREATE TRIGGER perfil_repartidor BEFORE INSERT OR UPDATE ON repartidor FOR EACH ROW EXECUTE FUNCTION validar_perfiles();
DROP TRIGGER IF EXISTS perfil_usuario ON usuario;
CREATE TRIGGER perfil_usuario BEFORE UPDATE ON usuario FOR EACH ROW EXECUTE FUNCTION validar_perfiles();

CREATE OR REPLACE FUNCTION proteger_paquete() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM usuario WHERE id=NEW.cliente_id AND rol='cliente') THEN
  RAISE EXCEPTION 'El propietario debe ser cliente' USING ERRCODE='23514';
 END IF;
 IF NEW.fecha_compromiso IS NULL THEN RAISE EXCEPTION 'Fecha compromiso requerida' USING ERRCODE='23514'; END IF;
 IF TG_OP='UPDATE' THEN
  IF OLD.despachado_at IS NOT NULL AND
    (NEW.peso,NEW.volumen,NEW.centro_id,NEW.cliente_id,NEW.codigo,NEW.fecha_compromiso)
     IS DISTINCT FROM (OLD.peso,OLD.volumen,OLD.centro_id,OLD.cliente_id,OLD.codigo,OLD.fecha_compromiso) THEN
   RAISE EXCEPTION 'Datos de carga, propietario, tracking y compromiso inmutables tras despacho' USING ERRCODE='23514';
  END IF;
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS proteger_ciclo ON paquete;
CREATE TRIGGER proteger_ciclo BEFORE INSERT OR UPDATE ON paquete FOR EACH ROW EXECUTE FUNCTION proteger_paquete();

CREATE OR REPLACE FUNCTION proteger_ruta() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE centro_rep integer; centro_veh integer;
BEGIN
 SELECT centro_id INTO centro_rep FROM repartidor WHERE id=NEW.repartidor_id;
 SELECT centro_id INTO centro_veh FROM vehiculo WHERE id=NEW.vehiculo_id;
 IF centro_rep IS DISTINCT FROM NEW.centro_id OR centro_veh IS DISTINCT FROM NEW.centro_id THEN
  RAISE EXCEPTION 'Vehículo y repartidor deben pertenecer al centro de la ruta' USING ERRCODE='23514';
 END IF;
 -- Solo las columnas de negocio quedan congeladas: trazado (Lab 2) puede completarse después.
 IF TG_OP='UPDATE' AND (NEW.centro_id,NEW.repartidor_id,NEW.vehiculo_id,NEW.fecha)
    IS DISTINCT FROM (OLD.centro_id,OLD.repartidor_id,OLD.vehiculo_id,OLD.fecha) AND EXISTS(SELECT 1 FROM ruta_paquete WHERE ruta_id=OLD.id) THEN
  RAISE EXCEPTION 'No se puede alterar una ruta con asignaciones' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS coherencia_ruta ON ruta;
CREATE TRIGGER coherencia_ruta BEFORE INSERT OR UPDATE ON ruta FOR EACH ROW EXECUTE FUNCTION proteger_ruta();

CREATE OR REPLACE FUNCTION proteger_vehiculo() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.centro_id<>OLD.centro_id AND EXISTS(SELECT 1 FROM ruta WHERE vehiculo_id=OLD.id) THEN
  RAISE EXCEPTION 'El vehículo tiene rutas en su centro original' USING ERRCODE='23514';
 END IF;
 IF EXISTS(SELECT 1 FROM ruta r JOIN ruta_paquete rp ON rp.ruta_id=r.id
    JOIN paquete p ON p.id=rp.paquete_id WHERE r.vehiculo_id=OLD.id
    GROUP BY r.id HAVING sum(p.peso)>NEW.capacidad_peso OR sum(p.volumen)>NEW.capacidad_volumen) THEN
  RAISE EXCEPTION 'La nueva capacidad es inferior a la carga de una ruta' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS capacidad_modificada ON vehiculo;
CREATE TRIGGER capacidad_modificada BEFORE UPDATE ON vehiculo FOR EACH ROW EXECUTE FUNCTION proteger_vehiculo();

CREATE OR REPLACE FUNCTION proteger_asignacion() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  IF OLD.resultado<>'Pendiente' THEN RAISE EXCEPTION 'No se elimina historial resuelto' USING ERRCODE='23514'; END IF;
  RETURN OLD;
 END IF;
 IF TG_OP='INSERT' AND NOT EXISTS(SELECT 1 FROM paquete p JOIN ruta r ON r.centro_id=p.centro_id
   WHERE p.id=NEW.paquete_id AND r.id=NEW.ruta_id AND p.estado IN ('Registrado','En centro','Reprogramado')) THEN
  RAISE EXCEPTION 'Paquete no elegible o de otro centro' USING ERRCODE='23514';
 END IF;
 IF TG_OP='UPDATE' AND (OLD.resultado<>'Pendiente' OR NEW.resultado='Pendiente'
  OR (NEW.ruta_id,NEW.paquete_id) IS DISTINCT FROM (OLD.ruta_id,OLD.paquete_id)) THEN
  RAISE EXCEPTION 'Una asignación resuelta no se reabre ni se mueve' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS coherencia_asignacion ON ruta_paquete;
CREATE TRIGGER coherencia_asignacion BEFORE INSERT OR UPDATE OR DELETE ON ruta_paquete FOR EACH ROW EXECUTE FUNCTION proteger_asignacion();



-- 05-loadData.sql
-- Datos locales opcionales; el realm JSON usa exactamente estos UUID.
INSERT INTO usuario(nombre,email,rol,keycloak_id) VALUES('despachador','despachador@grupo5.cl','despachador','50000000-0000-4000-8000-000000000001') ON CONFLICT(email) DO NOTHING;
INSERT INTO usuario(nombre,email,rol,keycloak_id) VALUES('repartidor1','repartidor1@grupo5.cl','repartidor','50000000-0000-4000-8000-000000000002') ON CONFLICT(email) DO NOTHING;
INSERT INTO usuario(nombre,email,rol,keycloak_id) VALUES('repartidor2','repartidor2@grupo5.cl','repartidor','50000000-0000-4000-8000-000000000003') ON CONFLICT(email) DO NOTHING;
INSERT INTO usuario(nombre,email,rol,keycloak_id) VALUES('cliente1','cliente1@grupo5.cl','cliente','50000000-0000-4000-8000-000000000004') ON CONFLICT(email) DO NOTHING;
INSERT INTO usuario(nombre,email,rol,keycloak_id) VALUES('cliente2','cliente2@grupo5.cl','cliente','50000000-0000-4000-8000-000000000005') ON CONFLICT(email) DO NOTHING;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM usuario WHERE email='despachador@grupo5.cl' AND keycloak_id='50000000-0000-4000-8000-000000000001' AND rol='despachador') THEN RAISE EXCEPTION 'Perfil de demostración incompatible: despachador'; END IF;
 IF NOT EXISTS(SELECT 1 FROM usuario WHERE email='repartidor1@grupo5.cl' AND keycloak_id='50000000-0000-4000-8000-000000000002' AND rol='repartidor') THEN RAISE EXCEPTION 'Perfil de demostración incompatible: repartidor1'; END IF;
 IF NOT EXISTS(SELECT 1 FROM usuario WHERE email='repartidor2@grupo5.cl' AND keycloak_id='50000000-0000-4000-8000-000000000003' AND rol='repartidor') THEN RAISE EXCEPTION 'Perfil de demostración incompatible: repartidor2'; END IF;
 IF NOT EXISTS(SELECT 1 FROM usuario WHERE email='cliente1@grupo5.cl' AND keycloak_id='50000000-0000-4000-8000-000000000004' AND rol='cliente') THEN RAISE EXCEPTION 'Perfil de demostración incompatible: cliente1'; END IF;
 IF NOT EXISTS(SELECT 1 FROM usuario WHERE email='cliente2@grupo5.cl' AND keycloak_id='50000000-0000-4000-8000-000000000005' AND rol='cliente') THEN RAISE EXCEPTION 'Perfil de demostración incompatible: cliente2'; END IF;
END $$;

INSERT INTO centro_distribucion(nombre,direccion,ciudad)
SELECT 'CD Santiago G5','Alameda 1000','Santiago' WHERE NOT EXISTS(SELECT 1 FROM centro_distribucion WHERE nombre='CD Santiago G5');
INSERT INTO centro_distribucion(nombre,direccion,ciudad)
SELECT 'CD Valparaiso G5','Errazuriz 700','Valparaiso' WHERE NOT EXISTS(SELECT 1 FROM centro_distribucion WHERE nombre='CD Valparaiso G5');
INSERT INTO centro_distribucion(nombre,direccion,ciudad)
SELECT 'CD Maipu G5','Av. Pajaritos 3000','Maipu' WHERE NOT EXISTS(SELECT 1 FROM centro_distribucion WHERE nombre='CD Maipu G5');
-- Lab 2: ubicación (lng lat) y cobertura de cada centro. Las coberturas de Santiago y Maipú no se solapan
-- (el borde oeste de Santiago está en lng -70.700 y el este de Maipú en lng -70.705 o más al oeste).
UPDATE centro_distribucion SET
 ubicacion = ST_SetSRID(ST_MakePoint(-70.6500,-33.4450),4326),
 cobertura = ST_Multi(ST_GeomFromText('POLYGON((-70.700 -33.440,-70.690 -33.405,-70.650 -33.395,-70.610 -33.400,-70.580 -33.425,-70.575 -33.465,-70.595 -33.495,-70.640 -33.505,-70.680 -33.495,-70.700 -33.470,-70.700 -33.440))',4326))
 WHERE nombre='CD Santiago G5';
UPDATE centro_distribucion SET
 ubicacion = ST_SetSRID(ST_MakePoint(-70.7580,-33.5110),4326),
 cobertura = ST_Multi(ST_GeomFromText('POLYGON((-70.830 -33.500,-70.800 -33.460,-70.760 -33.450,-70.720 -33.465,-70.705 -33.500,-70.715 -33.545,-70.760 -33.575,-70.810 -33.560,-70.830 -33.500))',4326))
 WHERE nombre='CD Maipu G5';
UPDATE centro_distribucion SET
 ubicacion = ST_SetSRID(ST_MakePoint(-71.6290,-33.0400),4326),
 cobertura = ST_Multi(ST_GeomFromText('POLYGON((-71.660 -33.040,-71.640 -33.065,-71.600 -33.070,-71.580 -33.040,-71.600 -33.015,-71.640 -33.015,-71.660 -33.040))',4326))
 WHERE nombre='CD Valparaiso G5';
INSERT INTO repartidor(usuario_id,centro_id)
SELECT u.id,c.id FROM usuario u JOIN centro_distribucion c ON c.nombre='CD Santiago G5'
WHERE u.email IN ('repartidor1@grupo5.cl','repartidor2@grupo5.cl') ON CONFLICT(usuario_id) DO NOTHING;
INSERT INTO vehiculo(patente,capacidad_peso,capacidad_volumen,centro_id)
SELECT 'G5-TEST',100,10,id FROM centro_distribucion WHERE nombre='CD Santiago G5' ON CONFLICT(patente) DO NOTHING;
DO $$ DECLARE actor integer; cli integer; centro integer; rep integer; veh integer; pid integer; rid integer; i integer;
 dir text[] := ARRAY['Av. Providencia 1234, Providencia','Av. Irarrazaval 2500, Nunoa','Huerfanos 1117, Santiago',
   'Av. Libertador Bernardo O''Higgins 3470, Estacion Central','Av. Departamental 1500, Macul'];
 lng numeric[] := ARRAY[-70.6120,-70.6000,-70.6560,-70.6830,-70.6050];
 lat numeric[] := ARRAY[-33.4250,-33.4540,-33.4400,-33.4520,-33.4850];
BEGIN
 SELECT id INTO actor FROM usuario WHERE email='despachador@grupo5.cl';
 PERFORM set_config('app.user_id',actor::text,true);
 SELECT id INTO cli FROM usuario WHERE email='cliente1@grupo5.cl';
 SELECT id INTO centro FROM centro_distribucion WHERE nombre='CD Santiago G5';
 SELECT id INTO veh FROM vehiculo WHERE patente='G5-TEST';
 FOR i IN 1..5 LOOP
  IF EXISTS(SELECT 1 FROM paquete WHERE codigo='G5-DEMO-'||i) THEN CONTINUE; END IF;
  INSERT INTO paquete(codigo,peso,volumen,direccion_destino,ubicacion_destino,fecha_compromiso,cliente_id,centro_id)
  VALUES('G5-DEMO-'||i,2,0.5,dir[i],ST_SetSRID(ST_MakePoint(lng[i],lat[i]),4326),
   now() + CASE WHEN i IN (2,4) THEN interval '-1 day' ELSE interval '1 day' END,cli,centro) RETURNING id INTO pid;
  INSERT INTO evento_seguimiento(paquete_id,estado,descripcion) VALUES(pid,'Registrado','Alta de demostración');
  SELECT r.id INTO rep FROM repartidor r JOIN usuario u ON u.id=r.usuario_id
   WHERE u.email=CASE WHEN i<=2 THEN 'repartidor1@grupo5.cl' ELSE 'repartidor2@grupo5.cl' END;
  CALL asignar_ruta(centro,rep,veh,now()::timestamp,ARRAY[pid],rid);
  IF i<5 THEN
   CALL registrar_entrega_exitosa(pid,rid);
   -- Punto real de entrega: a pocos metros del destino.
   UPDATE paquete SET ubicacion_entrega=ST_SetSRID(ST_MakePoint(lng[i]+0.0003,lat[i]-0.0002),4326) WHERE id=pid;
  END IF;
 END LOOP;
END $$;

-- Lab 2: paquetes adicionales con destino real repartidos por las coberturas (clustering y mapas).
-- plan: Registrado | En centro | En reparto | Entregado | Reprogramado (1 intento fallido)
--       | Reprogramado2 (2 fallidos) | Reintento (1 fallido y reasignado)
-- Valparaíso no recibe paquetes: sus coordenadas quedan fuera del bbox de Santiago de las pruebas.
DO $$ DECLARE actor integer; cli integer[]; rep integer; veh integer; pid integer; rid integer; ctr integer; r record; n integer := 0;
BEGIN
 SELECT id INTO actor FROM usuario WHERE email='despachador@grupo5.cl';
 PERFORM set_config('app.user_id',actor::text,true);
 SELECT array_agg(id ORDER BY email) INTO cli FROM usuario WHERE email IN ('cliente1@grupo5.cl','cliente2@grupo5.cl');
 SELECT id INTO veh FROM vehiculo WHERE patente='G5-TEST';
 SELECT r2.id INTO rep FROM repartidor r2 JOIN usuario u ON u.id=r2.usuario_id WHERE u.email='repartidor1@grupo5.cl';
 FOR r IN SELECT * FROM (VALUES
  ('G5-GEO-01','CD Santiago G5','Av. Providencia 2124, Providencia',-70.6075,-33.4225,'Registrado',3.5,0.6,2),
  ('G5-GEO-02','CD Santiago G5','Av. Pedro de Valdivia 1215, Providencia',-70.6100,-33.4290,'Registrado',1.2,0.2,1),
  ('G5-GEO-03','CD Santiago G5','Av. Grecia 840, Nunoa',-70.5990,-33.4560,'Registrado',6.0,1.1,3),
  ('G5-GEO-04','CD Santiago G5','Av. Irarrazaval 3100, Nunoa',-70.6030,-33.4540,'En centro',2.4,0.4,1),
  ('G5-GEO-05','CD Santiago G5','Bandera 341, Santiago',-70.6525,-33.4385,'Registrado',0.8,0.1,2),
  ('G5-GEO-06','CD Santiago G5','Av. Portugal 120, Santiago',-70.6350,-33.4460,'En centro',4.0,0.7,1),
  ('G5-GEO-07','CD Santiago G5','San Diego 540, Santiago',-70.6490,-33.4560,'Registrado',2.2,0.3,4),
  ('G5-GEO-08','CD Santiago G5','Alameda 3100, Estacion Central',-70.6780,-33.4510,'En reparto',5.5,0.9,1),
  ('G5-GEO-09','CD Santiago G5','Exposicion 270, Estacion Central',-70.6760,-33.4560,'Entregado',1.5,0.3,-1),
  ('G5-GEO-10','CD Santiago G5','Av. Carrascal 4500, Quinta Normal',-70.6830,-33.4320,'Reprogramado',3.0,0.5,-1),
  ('G5-GEO-11','CD Santiago G5','Gran Avenida 3500, San Miguel',-70.6500,-33.4900,'Reprogramado2',2.8,0.5,-2),
  ('G5-GEO-12','CD Santiago G5','Av. Vicuna Mackenna 6500, San Joaquin',-70.6120,-33.4900,'Reintento',4.5,0.8,1),
  ('G5-GEO-13','CD Maipu G5','Av. Pajaritos 3000, Maipu',-70.7580,-33.5010,'Registrado',2.0,0.4,2),
  ('G5-GEO-14','CD Maipu G5','Av. Los Pajaritos 1500, Maipu',-70.7500,-33.5150,'Registrado',3.2,0.6,1),
  ('G5-GEO-15','CD Maipu G5','Av. Pedro Aguirre Cerda 6500, Cerrillos',-70.7280,-33.4960,'En centro',1.0,0.2,3),
  ('G5-GEO-16','CD Maipu G5','Camino a Rinconada 1100, Maipu',-70.7900,-33.5100,'Registrado',7.5,1.4,2),
  ('G5-GEO-17','CD Maipu G5','Av. 5 de Abril 400, Maipu',-70.7680,-33.4850,'En centro',2.6,0.5,1),
  ('G5-GEO-18','CD Maipu G5','Av. Americo Vespucio 1900, Maipu',-70.7800,-33.5350,'Registrado',0.9,0.2,2)
 ) AS t(codigo,centro,direccion,lng,lat,plan,peso,volumen,dias) LOOP
  IF EXISTS(SELECT 1 FROM paquete WHERE codigo=r.codigo) THEN CONTINUE; END IF;
  n := n + 1;
  INSERT INTO paquete(codigo,peso,volumen,direccion_destino,ubicacion_destino,fecha_compromiso,cliente_id,centro_id)
  SELECT r.codigo,r.peso,r.volumen,r.direccion,ST_SetSRID(ST_MakePoint(r.lng,r.lat),4326),
         now() + r.dias * interval '1 day',cli[1],c.id
    FROM centro_distribucion c WHERE c.nombre=r.centro RETURNING id,centro_id INTO pid,ctr;
  INSERT INTO evento_seguimiento(paquete_id,estado,descripcion) VALUES(pid,'Registrado','Alta de demostración geoespacial');
  IF r.plan='En centro' THEN
   UPDATE paquete SET estado='En centro' WHERE id=pid;
   INSERT INTO evento_seguimiento(paquete_id,estado,descripcion) VALUES(pid,'En centro','Recibido en el centro');
  ELSIF r.plan <> 'Registrado' THEN
   -- Solo hay repartidor y vehículo en Santiago; los demás planes usan CD Santiago G5.
   CALL asignar_ruta(ctr,rep,veh,now()::timestamp,ARRAY[pid],rid);
   IF r.plan='Entregado' THEN
    CALL registrar_entrega_exitosa(pid,rid);
    UPDATE paquete SET ubicacion_entrega=ST_SetSRID(ST_MakePoint(r.lng+0.0002,r.lat+0.0001),4326) WHERE id=pid;
   ELSIF r.plan IN ('Reprogramado','Reprogramado2','Reintento') THEN
    CALL registrar_entrega_fallida(pid,rid,'Cliente ausente');
    IF r.plan IN ('Reprogramado2','Reintento') THEN
     CALL asignar_ruta(ctr,rep,veh,now()::timestamp,ARRAY[pid],rid);
     IF r.plan='Reprogramado2' THEN CALL registrar_entrega_fallida(pid,rid,'Dirección sin acceso'); END IF;
    END IF;
   END IF;
  END IF;
 END LOOP;
END $$;
REFRESH MATERIALIZED VIEW mv_rendimiento_entregas;


-- 06-comunas.sql
-- Comunas de Santiago (Lab 2). Fuente: Biblioteca del Congreso Nacional de Chile,
-- "División comunal" (comunas_final.zip, https://www.bcn.cl/siit/mapas_vectoriales).
-- Uso libre citando la fuente; información referencial, sin precisión geodésica.
-- Proceso: shp2pgsql -s 3857 (el .prj es Web Mercator) -> ST_SimplifyPreserveTopology(geom, 10)
-- en metros -> ST_Transform(geom, 4326), coordenadas con 6 decimales.
-- Incluye la provincia de Santiago y las comunas que intersectan las coberturas del seed.
INSERT INTO comuna (nombre, geom) VALUES ('Calera de Tango', ST_GeomFromText('MULTIPOLYGON(((-70.763489 -33.57464,-70.762786 -33.574687,-70.761717 -33.574076,-70.759232 -33.574112,-70.758354 -33.574235,-70.757702 -33.574612,-70.756447 -33.575661,-70.755332 -33.577077,-70.753123 -33.578839,-70.752783 -33.579433,-70.7531 -33.582044,-70.752714 -33.582565,-70.751353 -33.583763,-70.750839 -33.58447,-70.75017 -33.586211,-70.74904 -33.586926,-70.74731 -33.588424,-70.746794 -33.589058,-70.746065 -33.589989,-70.745338 -33.592135,-70.743832 -33.593851,-70.743182 -33.594272,-70.743485 -33.595001,-70.744933 -33.596412,-70.745895 -33.59716,-70.747472 -33.597748,-70.748759 -33.5984,-70.753332 -33.60129,-70.753779 -33.601771,-70.754386 -33.603169,-70.754358 -33.603593,-70.753715 -33.60443,-70.753085 -33.605864,-70.752064 -33.606982,-70.751286 -33.609292,-70.750214 -33.610595,-70.749186 -33.611391,-70.748384 -33.612505,-70.747921 -33.614075,-70.746968 -33.615882,-70.746727 -33.61754,-70.747065 -33.617949,-70.749066 -33.619071,-70.753539 -33.620111,-70.756791 -33.620616,-70.756962 -33.62089,-70.756912 -33.621166,-70.755883 -33.621917,-70.754594 -33.62336,-70.753644 -33.625305,-70.752549 -33.626883,-70.751683 -33.627539,-70.749942 -33.628438,-70.748742 -33.628868,-70.748364 -33.629196,-70.748107 -33.630073,-70.746287 -33.632489,-70.743743 -33.634456,-70.743109 -33.635707,-70.743067 -33.636351,-70.742749 -33.636953,-70.741117 -33.639137,-70.740493 -33.640939,-70.73799 -33.644928,-70.737016 -33.645723,-70.735606 -33.646446,-70.735494 -33.646406,-70.735742 -33.648134,-70.737724 -33.655996,-70.741779 -33.663237,-70.74353 -33.663334,-70.746024 -33.664065,-70.749157 -33.664426,-70.750283 -33.66414,-70.751776 -33.663307,-70.753024 -33.662966,-70.754206 -33.662851,-70.757197 -33.662909,-70.760055 -33.661727,-70.782956 -33.653183,-70.784055 -33.653342,-70.784517 -33.6542,-70.785252 -33.655158,-70.785997 -33.655521,-70.786497 -33.656205,-70.787281 -33.656934,-70.78879 -33.657909,-70.790073 -33.658503,-70.792533 -33.660163,-70.793686 -33.662225,-70.795228 -33.663868,-70.797842 -33.665313,-70.798346 -33.666186,-70.798447 -33.667491,-70.798754 -33.668281,-70.800092 -33.66857,-70.802465 -33.668412,-70.802378 -33.667828,-70.80254 -33.667252,-70.803883 -33.664919,-70.804554 -33.664104,-70.805629 -33.663316,-70.806707 -33.662249,-70.808025 -33.660614,-70.808277 -33.65764,-70.809306 -33.655342,-70.810975 -33.652948,-70.811261 -33.649556,-70.811664 -33.648029,-70.811764 -33.645974,-70.811667 -33.644569,-70.812149 -33.644117,-70.815204 -33.642793,-70.818451 -33.642376,-70.821175 -33.645774,-70.827019 -33.652428,-70.836348 -33.662456,-70.845004 -33.659417,-70.867145 -33.650613,-70.866937 -33.650083,-70.866354 -33.64952,-70.864505 -33.648402,-70.861567 -33.64711,-70.860291 -33.646128,-70.859238 -33.64495,-70.85773 -33.64378,-70.854294 -33.640539,-70.851684 -33.638526,-70.851333 -33.63815,-70.850884 -33.637281,-70.850392 -33.636828,-70.845712 -33.633908,-70.844159 -33.632234,-70.843682 -33.631655,-70.843622 -33.630319,-70.843366 -33.62991,-70.840957 -33.628387,-70.839001 -33.625693,-70.835162 -33.621262,-70.829609 -33.615632,-70.825325 -33.610797,-70.824595 -33.609555,-70.824128 -33.60831,-70.822215 -33.606275,-70.822692 -33.605937,-70.821712 -33.603299,-70.820239 -33.600264,-70.81915 -33.598696,-70.816824 -33.595857,-70.814179 -33.593539,-70.81111 -33.596199,-70.808592 -33.593694,-70.80782 -33.592417,-70.806517 -33.589208,-70.806026 -33.588895,-70.805822 -33.58739,-70.803502 -33.582756,-70.798069 -33.573332,-70.79089 -33.57723,-70.788667 -33.578294,-70.778843 -33.569153,-70.773136 -33.570856,-70.769851 -33.571603,-70.767613 -33.571893,-70.766739 -33.5722,-70.765518 -33.572733,-70.764954 -33.573109,-70.763489 -33.57464)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Cerrillos', ST_GeomFromText('MULTIPOLYGON(((-70.712278 -33.482044,-70.711878 -33.482665,-70.70315 -33.480627,-70.699072 -33.479923,-70.695813 -33.478929,-70.692154 -33.478099,-70.690742 -33.478224,-70.685697 -33.478108,-70.685556 -33.478616,-70.68563 -33.47978,-70.686137 -33.482058,-70.688169 -33.486827,-70.689649 -33.489879,-70.690968 -33.493243,-70.694186 -33.499759,-70.69689 -33.505671,-70.706003 -33.524131,-70.706233 -33.525378,-70.706741 -33.53124,-70.726398 -33.523915,-70.723916 -33.520757,-70.719856 -33.51613,-70.718523 -33.514083,-70.723337 -33.510036,-70.733927 -33.509764,-70.740087 -33.510123,-70.733924 -33.497354,-70.733337 -33.496376,-70.732237 -33.495329,-70.731548 -33.494907,-70.731457 -33.482758,-70.730282 -33.482914,-70.729469 -33.483319,-70.72857 -33.483397,-70.728099 -33.483305,-70.726631 -33.482277,-70.725811 -33.482321,-70.724673 -33.48268,-70.724522 -33.481494,-70.723735 -33.480466,-70.7233 -33.479199,-70.723156 -33.477846,-70.722231 -33.473486,-70.722406 -33.473384,-70.722006 -33.473449,-70.72015 -33.474935,-70.71775 -33.477221,-70.712278 -33.482044)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Cerro Navia', ST_GeomFromText('MULTIPOLYGON(((-70.719395 -33.413224,-70.716742 -33.414846,-70.71592 -33.415125,-70.716691 -33.416408,-70.718488 -33.424002,-70.72025 -33.430626,-70.721462 -33.43663,-70.722406 -33.438934,-70.723666 -33.438566,-70.724208 -33.437687,-70.727154 -33.437125,-70.72894 -33.43637,-70.73021 -33.436253,-70.734734 -33.436449,-70.740902 -33.43639,-70.74077 -33.4299,-70.746687 -33.429975,-70.750545 -33.429119,-70.752372 -33.42825,-70.754384 -33.428003,-70.75554 -33.427477,-70.756407 -33.427353,-70.760055 -33.427465,-70.7618 -33.427731,-70.762878 -33.427698,-70.764812 -33.426867,-70.766651 -33.425895,-70.767097 -33.426842,-70.767446 -33.42688,-70.768699 -33.426409,-70.769731 -33.425806,-70.772094 -33.425656,-70.775655 -33.424495,-70.776808 -33.423627,-70.777919 -33.421131,-70.778549 -33.420487,-70.779372 -33.420063,-70.779927 -33.419452,-70.780542 -33.418047,-70.781021 -33.417406,-70.781357 -33.417179,-70.782108 -33.416961,-70.782262 -33.413702,-70.777871 -33.413843,-70.776703 -33.413599,-70.775221 -33.413864,-70.773774 -33.413856,-70.77303 -33.414024,-70.772432 -33.414506,-70.771921 -33.414616,-70.77068 -33.414179,-70.770354 -33.414281,-70.76885 -33.414249,-70.762361 -33.412663,-70.759581 -33.412333,-70.755591 -33.412632,-70.752116 -33.41215,-70.748033 -33.412475,-70.743791 -33.41241,-70.740559 -33.412608,-70.736516 -33.412268,-70.731961 -33.412713,-70.730295 -33.413041,-70.728856 -33.413793,-70.727876 -33.413899,-70.723187 -33.412134,-70.722499 -33.411747,-70.722147 -33.412078,-70.719395 -33.413224)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Conchalí', ST_GeomFromText('MULTIPOLYGON(((-70.663135 -33.399235,-70.666704 -33.398955,-70.668154 -33.399126,-70.667075 -33.400136,-70.671902 -33.400288,-70.672177 -33.399716,-70.678984 -33.402185,-70.681934 -33.403018,-70.687325 -33.394164,-70.689931 -33.389387,-70.696931 -33.37377,-70.697887 -33.371984,-70.700316 -33.366169,-70.698602 -33.365888,-70.69184 -33.365918,-70.688904 -33.366272,-70.684137 -33.366517,-70.682932 -33.366722,-70.681803 -33.367047,-70.673102 -33.370323,-70.670935 -33.371258,-70.668931 -33.371886,-70.66006 -33.37521,-70.656825 -33.376536,-70.657733 -33.378398,-70.65712 -33.386783,-70.657404 -33.38884,-70.657187 -33.392937,-70.657865 -33.398429,-70.657995 -33.398482,-70.65815 -33.399078,-70.66021 -33.399418,-70.663135 -33.399235)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('El Bosque', ST_GeomFromText('MULTIPOLYGON(((-70.663241 -33.585164,-70.676675 -33.582439,-70.700798 -33.572966,-70.697094 -33.56483,-70.69682 -33.563819,-70.69705 -33.563722,-70.697019 -33.563154,-70.696664 -33.561103,-70.69546 -33.555898,-70.692918 -33.556131,-70.691948 -33.553601,-70.686241 -33.541171,-70.687611 -33.542144,-70.686039 -33.540371,-70.685383 -33.539118,-70.66825 -33.5454,-70.668086 -33.545615,-70.666665 -33.54637,-70.65678 -33.548023,-70.656806 -33.548218,-70.653197 -33.548792,-70.654708 -33.555,-70.654939 -33.554955,-70.655791 -33.558175,-70.656788 -33.562547,-70.659933 -33.573778,-70.660114 -33.573881,-70.660685 -33.575668,-70.663241 -33.585164)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Estación Central', ST_GeomFromText('MULTIPOLYGON(((-70.679454 -33.446017,-70.679089 -33.448368,-70.679016 -33.45073,-70.677933 -33.450492,-70.677831 -33.450944,-70.679048 -33.469437,-70.679692 -33.470081,-70.680074 -33.470715,-70.672939 -33.470634,-70.672777 -33.475177,-70.672612 -33.475463,-70.671983 -33.475829,-70.672017 -33.476533,-70.673609 -33.476447,-70.676261 -33.476669,-70.680755 -33.476479,-70.680932 -33.478464,-70.681344 -33.478554,-70.681322 -33.478363,-70.685697 -33.478108,-70.690742 -33.478224,-70.692154 -33.478099,-70.695813 -33.478929,-70.699072 -33.479923,-70.70315 -33.480627,-70.711878 -33.482665,-70.712278 -33.482044,-70.71775 -33.477221,-70.72015 -33.474935,-70.722006 -33.473449,-70.722627 -33.473317,-70.722781 -33.473007,-70.723521 -33.472763,-70.733805 -33.469624,-70.731406 -33.468141,-70.731293 -33.454914,-70.713457 -33.458366,-70.711899 -33.458433,-70.710416 -33.458291,-70.705586 -33.45716,-70.706235 -33.452369,-70.706815 -33.450801,-70.707092 -33.448793,-70.698262 -33.447717,-70.692314 -33.447936,-70.692075 -33.445254,-70.691848 -33.44449,-70.679563 -33.443934,-70.679454 -33.446017)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Huechuraba', ST_GeomFromText('MULTIPOLYGON(((-70.689283 -33.366237,-70.689206 -33.365575,-70.689438 -33.363803,-70.692176 -33.355631,-70.692801 -33.352915,-70.693358 -33.351608,-70.690346 -33.349171,-70.688691 -33.347491,-70.688553 -33.346906,-70.687846 -33.345558,-70.68758 -33.342904,-70.687205 -33.342283,-70.685248 -33.340679,-70.682689 -33.339873,-70.680406 -33.338379,-70.680203 -33.338075,-70.680097 -33.337549,-70.680851 -33.336435,-70.681148 -33.335752,-70.680876 -33.334166,-70.681052 -33.333253,-70.681548 -33.332058,-70.681291 -33.331,-70.680545 -33.330812,-70.679155 -33.330011,-70.67822 -33.329668,-70.673505 -33.329769,-70.671947 -33.329179,-70.670155 -33.328985,-70.667552 -33.328138,-70.666147 -33.32871,-70.662621 -33.329389,-70.661421 -33.329036,-70.658696 -33.328495,-70.658166 -33.328521,-70.65773 -33.328772,-70.657321 -33.329559,-70.655396 -33.332068,-70.65408 -33.333,-70.652242 -33.333778,-70.651696 -33.334114,-70.651194 -33.334628,-70.650406 -33.335578,-70.649873 -33.336717,-70.649534 -33.337147,-70.647834 -33.338335,-70.647209 -33.3392,-70.647182 -33.339731,-70.646898 -33.340122,-70.645959 -33.340927,-70.645117 -33.341875,-70.643028 -33.342378,-70.642242 -33.34222,-70.639411 -33.342742,-70.63851 -33.342755,-70.636591 -33.341976,-70.63557 -33.341228,-70.634742 -33.340843,-70.63365 -33.340449,-70.632862 -33.340335,-70.63157 -33.340776,-70.628772 -33.340633,-70.626533 -33.340955,-70.625007 -33.340766,-70.624107 -33.340779,-70.621075 -33.34214,-70.620377 -33.342336,-70.619527 -33.342396,-70.618636 -33.34223,-70.618015 -33.341942,-70.616696 -33.34185,-70.616069 -33.341693,-70.613993 -33.340868,-70.611062 -33.340228,-70.610177 -33.339931,-70.607866 -33.339583,-70.605847 -33.339732,-70.603303 -33.338755,-70.601522 -33.338381,-70.60056 -33.338567,-70.598344 -33.338443,-70.596524 -33.337802,-70.596222 -33.337481,-70.596093 -33.337059,-70.59534 -33.338115,-70.594972 -33.338398,-70.594228 -33.338582,-70.592403 -33.338675,-70.591417 -33.33921,-70.590929 -33.339739,-70.590609 -33.34044,-70.590267 -33.342152,-70.588879 -33.345758,-70.588108 -33.346709,-70.583115 -33.350675,-70.582515 -33.350966,-70.582754 -33.351376,-70.583811 -33.352408,-70.585607 -33.353012,-70.586833 -33.354251,-70.587252 -33.354454,-70.589788 -33.354631,-70.592041 -33.355229,-70.592628 -33.355535,-70.595038 -33.357978,-70.596383 -33.358866,-70.597367 -33.360456,-70.601062 -33.362708,-70.597746 -33.365294,-70.59734 -33.365787,-70.597605 -33.371219,-70.597778 -33.371565,-70.599088 -33.372803,-70.599822 -33.374326,-70.600089 -33.375333,-70.60002 -33.378365,-70.600156 -33.37899,-70.601002 -33.379816,-70.602896 -33.381185,-70.603619 -33.382116,-70.603883 -33.382949,-70.603658 -33.384276,-70.603262 -33.385326,-70.602818 -33.385994,-70.602001 -33.386736,-70.601521 -33.387753,-70.601451 -33.388485,-70.601713 -33.389144,-70.602265 -33.389833,-70.605857 -33.393166,-70.60743 -33.395167,-70.608542 -33.39686,-70.609291 -33.399184,-70.610071 -33.400986,-70.610486 -33.40321,-70.610561 -33.405017,-70.618043 -33.399165,-70.62162 -33.39673,-70.622323 -33.396023,-70.624091 -33.394712,-70.627894 -33.392585,-70.641379 -33.382695,-70.644202 -33.381215,-70.652821 -33.377903,-70.656189 -33.376778,-70.659244 -33.375518,-70.668183 -33.372159,-70.670935 -33.371258,-70.673102 -33.370323,-70.681803 -33.367047,-70.684137 -33.366517,-70.689283 -33.366237)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Independencia', ST_GeomFromText('MULTIPOLYGON(((-70.658167 -33.399142,-70.658289 -33.399704,-70.658175 -33.400553,-70.657211 -33.405254,-70.653106 -33.406479,-70.653287 -33.407344,-70.653146 -33.407366,-70.653203 -33.409307,-70.653558 -33.409303,-70.653575 -33.410497,-70.653482 -33.412932,-70.652816 -33.412937,-70.652911 -33.41747,-70.651779 -33.41745,-70.650113 -33.4177,-70.651044 -33.423356,-70.651721 -33.431166,-70.651606 -33.432151,-70.661277 -33.429937,-70.667998 -33.427761,-70.671387 -33.426515,-70.671183 -33.425951,-70.671751 -33.42555,-70.674476 -33.422113,-70.677128 -33.420012,-70.67778 -33.419345,-70.678279 -33.418545,-70.678702 -33.417331,-70.679298 -33.413855,-70.680427 -33.405989,-70.680599 -33.405419,-70.681934 -33.403018,-70.678984 -33.402185,-70.672177 -33.399716,-70.671902 -33.400288,-70.667075 -33.400136,-70.668154 -33.399126,-70.666704 -33.398955,-70.66021 -33.399418,-70.658449 -33.399061,-70.658167 -33.399142)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('La Cisterna', ST_GeomFromText('MULTIPOLYGON(((-70.652862 -33.547609,-70.653197 -33.548792,-70.656806 -33.548218,-70.65678 -33.548023,-70.666665 -33.54637,-70.668086 -33.545615,-70.66825 -33.5454,-70.685764 -33.538975,-70.677024 -33.523147,-70.675097 -33.519335,-70.671235 -33.510698,-70.658071 -33.514705,-70.644621 -33.517367,-70.647708 -33.528235,-70.648003 -33.528614,-70.651108 -33.539787,-70.650916 -33.540186,-70.650988 -33.540844,-70.652862 -33.547609)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('La Florida', ST_GeomFromText('MULTIPOLYGON(((-70.439463 -33.492062,-70.437851 -33.4922,-70.437796 -33.494107,-70.437368 -33.495445,-70.437153 -33.497041,-70.437247 -33.49804,-70.438383 -33.499266,-70.439206 -33.500468,-70.443109 -33.504183,-70.444181 -33.504475,-70.446486 -33.504713,-70.448465 -33.505164,-70.450519 -33.506069,-70.451863 -33.507123,-70.452835 -33.508199,-70.454776 -33.509859,-70.45543 -33.510814,-70.460136 -33.514662,-70.46146 -33.515505,-70.463292 -33.516008,-70.463924 -33.516287,-70.464558 -33.516757,-70.46584 -33.51846,-70.466197 -33.519362,-70.466556 -33.52036,-70.467476 -33.524215,-70.468004 -33.525115,-70.468758 -33.525918,-70.469228 -33.526771,-70.470548 -33.527281,-70.473631 -33.528023,-70.475248 -33.528943,-70.476165 -33.529266,-70.478184 -33.530721,-70.479796 -33.531656,-70.480035 -33.532322,-70.480015 -33.534469,-70.479806 -33.535569,-70.479998 -33.536856,-70.480924 -33.537656,-70.484587 -33.538614,-70.485852 -33.539267,-70.486842 -33.540496,-70.486754 -33.542024,-70.486983 -33.543229,-70.487546 -33.543431,-70.488778 -33.543472,-70.489548 -33.543784,-70.491861 -33.544256,-70.492663 -33.544209,-70.494505 -33.543704,-70.496979 -33.543483,-70.498207 -33.543568,-70.498942 -33.543843,-70.50036 -33.544989,-70.501944 -33.545794,-70.502362 -33.546314,-70.504083 -33.546485,-70.510503 -33.544966,-70.511515 -33.544652,-70.51358 -33.543758,-70.514535 -33.543531,-70.518013 -33.543104,-70.521564 -33.542906,-70.525074 -33.543276,-70.527137 -33.543919,-70.52788 -33.544053,-70.530446 -33.544164,-70.531363 -33.544439,-70.532114 -33.545003,-70.53299 -33.546185,-70.534541 -33.546881,-70.534756 -33.547229,-70.535279 -33.547603,-70.536789 -33.548333,-70.537482 -33.548849,-70.538919 -33.549499,-70.539835 -33.549727,-70.540567 -33.550206,-70.541287 -33.550443,-70.543778 -33.55087,-70.544757 -33.551457,-70.545472 -33.551413,-70.545894 -33.551514,-70.546788 -33.552031,-70.547206 -33.55185,-70.547567 -33.550858,-70.548066 -33.550535,-70.548512 -33.549578,-70.549008 -33.549043,-70.549716 -33.548611,-70.550886 -33.548138,-70.551431 -33.548025,-70.5544 -33.547914,-70.568452 -33.547485,-70.562385 -33.554684,-70.559183 -33.558757,-70.557358 -33.560783,-70.584473 -33.565585,-70.583739 -33.569456,-70.588467 -33.569996,-70.588503 -33.569773,-70.59224 -33.570117,-70.597366 -33.568088,-70.598306 -33.567489,-70.598799 -33.567294,-70.599327 -33.567251,-70.599949 -33.567297,-70.606812 -33.569112,-70.611272 -33.570566,-70.612516 -33.562184,-70.61044 -33.561963,-70.614858 -33.546524,-70.614824 -33.546398,-70.613711 -33.546569,-70.61056 -33.546655,-70.609749 -33.526187,-70.611563 -33.510388,-70.613664 -33.508352,-70.610634 -33.508415,-70.601892 -33.509038,-70.591987 -33.50983,-70.59016 -33.510146,-70.58818 -33.510293,-70.587101 -33.510043,-70.57993 -33.510642,-70.576158 -33.510763,-70.570663 -33.511366,-70.566434 -33.511637,-70.564706 -33.511448,-70.555078 -33.512081,-70.541708 -33.512531,-70.538881 -33.512059,-70.537207 -33.511253,-70.528503 -33.508618,-70.526389 -33.508268,-70.52464 -33.50829,-70.524142 -33.507995,-70.522136 -33.506179,-70.51942 -33.504709,-70.517828 -33.503489,-70.517047 -33.502409,-70.516322 -33.502004,-70.51475 -33.501836,-70.512498 -33.501337,-70.509984 -33.50118,-70.506017 -33.499988,-70.504352 -33.499708,-70.502916 -33.499613,-70.502289 -33.499695,-70.500866 -33.500389,-70.500504 -33.500205,-70.500667 -33.499264,-70.500563 -33.498439,-70.50015 -33.497918,-70.499745 -33.49781,-70.499206 -33.497779,-70.498404 -33.498089,-70.496541 -33.499276,-70.495917 -33.499509,-70.493676 -33.499574,-70.492871 -33.499734,-70.492518 -33.500039,-70.49235 -33.500717,-70.491728 -33.501063,-70.491369 -33.50103,-70.490736 -33.500737,-70.489883 -33.500709,-70.489438 -33.50094,-70.488956 -33.501547,-70.488375 -33.501667,-70.485683 -33.501624,-70.485231 -33.501442,-70.484728 -33.500884,-70.484672 -33.500208,-70.48435 -33.499761,-70.48295 -33.499177,-70.482176 -33.498472,-70.481452 -33.498105,-70.481083 -33.497508,-70.480766 -33.497324,-70.480136 -33.497219,-70.478555 -33.496562,-70.477191 -33.495451,-70.476785 -33.495343,-70.473015 -33.495162,-70.472427 -33.494869,-70.471978 -33.494836,-70.470329 -33.495457,-70.469969 -33.495386,-70.469517 -33.495166,-70.46906 -33.494645,-70.467908 -33.492818,-70.467498 -33.492447,-70.46673 -33.492118,-70.464494 -33.49252,-70.463102 -33.492386,-70.462702 -33.492579,-70.462 -33.493527,-70.46169 -33.493756,-70.460665 -33.494144,-70.458741 -33.494429,-70.457721 -33.495118,-70.456026 -33.495664,-70.453652 -33.495842,-70.452485 -33.495743,-70.451097 -33.495909,-70.450782 -33.495838,-70.450098 -33.495169,-70.449059 -33.494731,-70.448288 -33.494214,-70.44734 -33.493811,-70.446079 -33.493526,-70.444585 -33.492679,-70.443189 -33.492319,-70.441301 -33.492041,-70.439463 -33.492062)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('La Granja', ST_GeomFromText('MULTIPOLYGON(((-70.636587 -33.518887,-70.636595 -33.518729,-70.635461 -33.518567,-70.627252 -33.517704,-70.619926 -33.514328,-70.615016 -33.513108,-70.611266 -33.513059,-70.609749 -33.526187,-70.61056 -33.546655,-70.613711 -33.546569,-70.614824 -33.546398,-70.614858 -33.546524,-70.612231 -33.555612,-70.630709 -33.559808,-70.631873 -33.554266,-70.631793 -33.554186,-70.632926 -33.549346,-70.634102 -33.542666,-70.63476 -33.532888,-70.635079 -33.530532,-70.635462 -33.529148,-70.636587 -33.518887)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('La Pintana', ST_GeomFromText('MULTIPOLYGON(((-70.632464 -33.558143,-70.63102 -33.558066,-70.630709 -33.559808,-70.612231 -33.555612,-70.61044 -33.561963,-70.612516 -33.562184,-70.611272 -33.570566,-70.609402 -33.586705,-70.609353 -33.586801,-70.608523 -33.586922,-70.607774 -33.591443,-70.607482 -33.59427,-70.607255 -33.594239,-70.605965 -33.602019,-70.619581 -33.603859,-70.62692 -33.604673,-70.626591 -33.610653,-70.626413 -33.618635,-70.628485 -33.626453,-70.628683 -33.627794,-70.643142 -33.627223,-70.642214 -33.619832,-70.644347 -33.619621,-70.643157 -33.609909,-70.670615 -33.607477,-70.666814 -33.596524,-70.662819 -33.583886,-70.660685 -33.575668,-70.660114 -33.573881,-70.659933 -33.573778,-70.656788 -33.562547,-70.654939 -33.554955,-70.632464 -33.558143)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('La Reina', ST_GeomFromText('MULTIPOLYGON(((-70.539081 -33.428925,-70.539093 -33.430074,-70.538877 -33.431272,-70.537934 -33.433433,-70.523029 -33.431611,-70.521365 -33.43247,-70.51939 -33.433139,-70.516957 -33.434707,-70.515998 -33.435136,-70.515025 -33.435378,-70.509478 -33.435707,-70.508156 -33.43615,-70.504555 -33.438193,-70.502897 -33.439558,-70.500832 -33.442271,-70.500496 -33.44316,-70.500189 -33.443524,-70.498102 -33.444927,-70.49764 -33.445358,-70.497222 -33.446085,-70.496215 -33.446687,-70.495986 -33.446985,-70.49596 -33.447739,-70.496351 -33.449996,-70.496357 -33.45039,-70.49613 -33.450819,-70.495823 -33.451183,-70.494161 -33.452318,-70.492816 -33.453711,-70.489683 -33.455716,-70.489459 -33.456374,-70.489 -33.45697,-70.488787 -33.458218,-70.487826 -33.459246,-70.487566 -33.460003,-70.487143 -33.460467,-70.486947 -33.461752,-70.493726 -33.461567,-70.503685 -33.461094,-70.507116 -33.460842,-70.511486 -33.460341,-70.516039 -33.460038,-70.518204 -33.460011,-70.521402 -33.459599,-70.529549 -33.459142,-70.529539 -33.459452,-70.529882 -33.460111,-70.530305 -33.461695,-70.530563 -33.463748,-70.531007 -33.465044,-70.531246 -33.465439,-70.531423 -33.465447,-70.540351 -33.462963,-70.542268 -33.462869,-70.544171 -33.463659,-70.547614 -33.463224,-70.550899 -33.462639,-70.562347 -33.462482,-70.565197 -33.461575,-70.572401 -33.458968,-70.570811 -33.453509,-70.57231 -33.443903,-70.573351 -33.438607,-70.573608 -33.437936,-70.575831 -33.436752,-70.578745 -33.435753,-70.580059 -33.435099,-70.582749 -33.43345,-70.583932 -33.432443,-70.584438 -33.431784,-70.584124 -33.431677,-70.5786 -33.431352,-70.565076 -33.430939,-70.554075 -33.430428,-70.547332 -33.429773,-70.546919 -33.429873,-70.539081 -33.428925)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Las Condes', ST_GeomFromText('MULTIPOLYGON(((-70.532352 -33.382168,-70.529351 -33.379517,-70.528749 -33.378649,-70.527613 -33.377565,-70.524944 -33.375874,-70.522411 -33.374961,-70.516413 -33.372206,-70.512635 -33.370999,-70.508572 -33.370264,-70.506072 -33.370038,-70.505327 -33.369872,-70.504398 -33.369557,-70.499275 -33.367159,-70.495699 -33.366956,-70.495237 -33.366727,-70.493906 -33.365183,-70.492776 -33.36462,-70.490826 -33.364474,-70.48849 -33.364712,-70.485722 -33.364542,-70.484655 -33.364302,-70.484175 -33.364317,-70.483421 -33.364831,-70.482049 -33.365057,-70.480877 -33.365636,-70.478502 -33.366314,-70.476532 -33.367381,-70.475909 -33.367919,-70.47553 -33.36842,-70.475475 -33.36878,-70.475929 -33.369065,-70.477235 -33.369503,-70.478713 -33.370356,-70.480996 -33.371221,-70.481357 -33.371574,-70.481307 -33.372824,-70.482252 -33.37418,-70.482411 -33.37519,-70.483502 -33.376842,-70.483731 -33.377791,-70.483612 -33.379161,-70.48293 -33.380715,-70.482029 -33.381975,-70.481053 -33.382939,-70.47993 -33.383606,-70.479584 -33.384086,-70.479523 -33.384682,-70.480037 -33.385747,-70.480122 -33.386578,-70.479789 -33.387831,-70.479308 -33.388729,-70.479176 -33.389326,-70.478485 -33.390405,-70.477295 -33.391311,-70.477159 -33.39167,-70.477551 -33.393866,-70.477134 -33.394347,-70.474088 -33.394561,-70.473454 -33.394807,-70.471682 -33.394828,-70.46941 -33.394676,-70.467432 -33.395116,-70.464809 -33.395147,-70.462826 -33.395349,-70.461697 -33.39566,-70.460572 -33.396208,-70.459372 -33.396579,-70.456544 -33.397088,-70.454914 -33.397107,-70.454492 -33.39735,-70.454235 -33.398959,-70.453401 -33.39998,-70.453418 -33.400991,-70.453227 -33.402302,-70.453421 -33.405452,-70.453732 -33.407055,-70.453757 -33.408542,-70.45405 -33.409133,-70.453535 -33.416515,-70.453055 -33.417532,-70.451524 -33.419275,-70.450053 -33.420422,-70.448726 -33.421687,-70.445993 -33.423682,-70.444869 -33.424349,-70.442822 -33.424968,-70.437382 -33.42628,-70.436182 -33.426651,-70.434985 -33.4272,-70.434017 -33.428758,-70.433658 -33.432807,-70.432211 -33.435381,-70.430918 -33.438727,-70.431002 -33.439559,-70.431524 -33.441099,-70.432137 -33.443828,-70.432151 -33.444721,-70.431469 -33.446335,-70.429377 -33.448619,-70.428897 -33.449636,-70.428648 -33.45172,-70.429181 -33.453975,-70.428366 -33.456185,-70.428114 -33.458151,-70.428422 -33.459575,-70.429601 -33.462238,-70.430687 -33.463534,-70.431613 -33.463761,-70.433261 -33.464694,-70.434126 -33.465517,-70.434632 -33.466106,-70.435445 -33.468059,-70.435324 -33.46931,-70.433527 -33.472245,-70.433404 -33.473377,-70.433973 -33.477772,-70.434014 -33.48027,-70.434164 -33.480744,-70.434884 -33.48139,-70.43617 -33.481851,-70.437758 -33.483498,-70.439004 -33.485863,-70.439153 -33.486605,-70.441652 -33.486281,-70.443949 -33.485599,-70.445863 -33.485412,-70.446874 -33.48504,-70.449972 -33.483168,-70.452112 -33.482454,-70.454392 -33.480756,-70.455943 -33.479885,-70.457217 -33.478886,-70.458534 -33.478084,-70.460076 -33.476755,-70.461121 -33.476054,-70.461705 -33.475883,-70.464049 -33.475691,-70.465726 -33.475409,-70.468854 -33.475307,-70.471986 -33.475434,-70.473576 -33.474661,-70.475045 -33.473594,-70.476738 -33.471935,-70.477499 -33.470647,-70.478803 -33.469123,-70.483544 -33.465002,-70.484317 -33.464435,-70.485793 -33.46386,-70.486486 -33.463196,-70.486935 -33.46201,-70.486994 -33.460862,-70.487143 -33.460467,-70.487566 -33.460003,-70.487826 -33.459246,-70.488787 -33.458218,-70.489 -33.45697,-70.489459 -33.456374,-70.489683 -33.455716,-70.492816 -33.453711,-70.494161 -33.452318,-70.495823 -33.451183,-70.49613 -33.450819,-70.496357 -33.45039,-70.496351 -33.449996,-70.495954 -33.447378,-70.495986 -33.446985,-70.496215 -33.446687,-70.497222 -33.446085,-70.49764 -33.445358,-70.498102 -33.444927,-70.500189 -33.443524,-70.500496 -33.44316,-70.500832 -33.442271,-70.502897 -33.439558,-70.504555 -33.438193,-70.508156 -33.43615,-70.509478 -33.435707,-70.515025 -33.435378,-70.515998 -33.435136,-70.516957 -33.434707,-70.51939 -33.433139,-70.521365 -33.43247,-70.523029 -33.431611,-70.537934 -33.433433,-70.538877 -33.431272,-70.539093 -33.430074,-70.539081 -33.428925,-70.546919 -33.429873,-70.547332 -33.429773,-70.554075 -33.430428,-70.565076 -33.430939,-70.5786 -33.431352,-70.584124 -33.431677,-70.584446 -33.431784,-70.585395 -33.430712,-70.58742 -33.428939,-70.597882 -33.420771,-70.599161 -33.420032,-70.601029 -33.418664,-70.601722 -33.417763,-70.602568 -33.417373,-70.604669 -33.417057,-70.607873 -33.415484,-70.606528 -33.410696,-70.60587 -33.409278,-70.605494 -33.409283,-70.602263 -33.408404,-70.599163 -33.408247,-70.59415 -33.406339,-70.586645 -33.404169,-70.571944 -33.398144,-70.561611 -33.394956,-70.552537 -33.391773,-70.548278 -33.390077,-70.547235 -33.389508,-70.543429 -33.388143,-70.53734 -33.385364,-70.534943 -33.384142,-70.533885 -33.383816,-70.532352 -33.382168)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Lo Barnechea', ST_GeomFromText('MULTIPOLYGON(((-70.217375 -33.222114,-70.217597 -33.222981,-70.218898 -33.223762,-70.2202 -33.22427,-70.220719 -33.22697,-70.22276 -33.22791,-70.223321 -33.230266,-70.223147 -33.231653,-70.222369 -33.23293,-70.22228 -33.234038,-70.221511 -33.236336,-70.22082 -33.237353,-70.219735 -33.237875,-70.218979 -33.238405,-70.217782 -33.238526,-70.215212 -33.237247,-70.21432 -33.23705,-70.214362 -33.237398,-70.216657 -33.23887,-70.21694 -33.23939,-70.216427 -33.240708,-70.214645 -33.244202,-70.213418 -33.24564,-70.21286 -33.246141,-70.211602 -33.246534,-70.210423 -33.247083,-70.209404 -33.247936,-70.208224 -33.250119,-70.208516 -33.251243,-70.209068 -33.252453,-70.20999 -33.25338,-70.210454 -33.256218,-70.210381 -33.257552,-70.210773 -33.258459,-70.210548 -33.259342,-70.20944 -33.260191,-70.20572 -33.261975,-70.204532 -33.262672,-70.203553 -33.264418,-70.202707 -33.265349,-70.200861 -33.266763,-70.20009 -33.267922,-70.19946 -33.269753,-70.198392 -33.271496,-70.198255 -33.272382,-70.198895 -33.273591,-70.200221 -33.276835,-70.200475 -33.278629,-70.199487 -33.280522,-70.199161 -33.283257,-70.199029 -33.28726,-70.199304 -33.290315,-70.198882 -33.29156,-70.197108 -33.293274,-70.196136 -33.294871,-70.195008 -33.296089,-70.192902 -33.297417,-70.192134 -33.298504,-70.190073 -33.302211,-70.187974 -33.305025,-70.18733 -33.307077,-70.186526 -33.308829,-70.18674 -33.311364,-70.186326 -33.31246,-70.184867 -33.314853,-70.183617 -33.318295,-70.182632 -33.320112,-70.182318 -33.320991,-70.182081 -33.322094,-70.182116 -33.323064,-70.182695 -33.325388,-70.182693 -33.327018,-70.18256 -33.327832,-70.18184 -33.32966,-70.181586 -33.33106,-70.181588 -33.332622,-70.182338 -33.336659,-70.182084 -33.338059,-70.180373 -33.340222,-70.179164 -33.341287,-70.17848 -33.34245,-70.178045 -33.343919,-70.177202 -33.344778,-70.175917 -33.345615,-70.175868 -33.346504,-70.17618 -33.34726,-70.17703 -33.347887,-70.179091 -33.349008,-70.180237 -33.350687,-70.179819 -33.351855,-70.178363 -33.354176,-70.177314 -33.355545,-70.177261 -33.356511,-70.179559 -33.358159,-70.180566 -33.359162,-70.181223 -33.360079,-70.181454 -33.360682,-70.181625 -33.362464,-70.182181 -33.362742,-70.182974 -33.362867,-70.186922 -33.363115,-70.189997 -33.364676,-70.191227 -33.36584,-70.191831 -33.366629,-70.1921 -33.367279,-70.192217 -33.367923,-70.192065 -33.369291,-70.1922 -33.369616,-70.192486 -33.369947,-70.19359 -33.370661,-70.194183 -33.371643,-70.194405 -33.372453,-70.194432 -33.373346,-70.19424 -33.374077,-70.193342 -33.375159,-70.193208 -33.375505,-70.193215 -33.376082,-70.193449 -33.376667,-70.194024 -33.377293,-70.195259 -33.377692,-70.19596 -33.378107,-70.197339 -33.37934,-70.197947 -33.380066,-70.198438 -33.380824,-70.198737 -33.381633,-70.199055 -33.384843,-70.200552 -33.38672,-70.202562 -33.390347,-70.202791 -33.391026,-70.203182 -33.391551,-70.203807 -33.391962,-70.206199 -33.392789,-70.207202 -33.393273,-70.209043 -33.39443,-70.210162 -33.394861,-70.212457 -33.395395,-70.213311 -33.395811,-70.216455 -33.398905,-70.217771 -33.400617,-70.218158 -33.401911,-70.218081 -33.402611,-70.217144 -33.403728,-70.216953 -33.404423,-70.217003 -33.406978,-70.217663 -33.40953,-70.218115 -33.410669,-70.21898 -33.412265,-70.219414 -33.412701,-70.22151 -33.414088,-70.224131 -33.414927,-70.22509 -33.415505,-70.226001 -33.416279,-70.226567 -33.417066,-70.228838 -33.419455,-70.232123 -33.421401,-70.234245 -33.423018,-70.235816 -33.423556,-70.236176 -33.423957,-70.236251 -33.424663,-70.236064 -33.425295,-70.236249 -33.426099,-70.238315 -33.429439,-70.238856 -33.430005,-70.239373 -33.430309,-70.241248 -33.430863,-70.241761 -33.431936,-70.24282 -33.432779,-70.243444 -33.434622,-70.24418 -33.435803,-70.245027 -33.436345,-70.245997 -33.436733,-70.248594 -33.437347,-70.250058 -33.438457,-70.250952 -33.438842,-70.253602 -33.439169,-70.254125 -33.439378,-70.25473 -33.440172,-70.255158 -33.441485,-70.255694 -33.44242,-70.257637 -33.443724,-70.259612 -33.444218,-70.263335 -33.444275,-70.266825 -33.445373,-70.272765 -33.449149,-70.274553 -33.45087,-70.276192 -33.45281,-70.277102 -33.453426,-70.281647 -33.455423,-70.282552 -33.455643,-70.283455 -33.453695,-70.284314 -33.452827,-70.285336 -33.452366,-70.286593 -33.452162,-70.289344 -33.451979,-70.291277 -33.451255,-70.292285 -33.451046,-70.29515 -33.451335,-70.297178 -33.451714,-70.298356 -33.45206,-70.29899 -33.452499,-70.29933 -33.453498,-70.299437 -33.455583,-70.298985 -33.457178,-70.2992 -33.45828,-70.300832 -33.460761,-70.304653 -33.464532,-70.30559 -33.46499,-70.306604 -33.465295,-70.308917 -33.465711,-70.311411 -33.465842,-70.315045 -33.466565,-70.315926 -33.467269,-70.31749 -33.468927,-70.319315 -33.471253,-70.320816 -33.472449,-70.32196 -33.472821,-70.325262 -33.473126,-70.326469 -33.47337,-70.328279 -33.474163,-70.330539 -33.474942,-70.33218 -33.475932,-70.333826 -33.476395,-70.334548 -33.476719,-70.335793 -33.478113,-70.33692 -33.479971,-70.338166 -33.481355,-70.340673 -33.484553,-70.343272 -33.486285,-70.344913 -33.487847,-70.346479 -33.488987,-70.348216 -33.48994,-70.349773 -33.490484,-70.35047 -33.490858,-70.351401 -33.491609,-70.3513 -33.490578,-70.351747 -33.488631,-70.352879 -33.486944,-70.35334 -33.48661,-70.353816 -33.48643,-70.355294 -33.486269,-70.356758 -33.486347,-70.35738 -33.486487,-70.358471 -33.487015,-70.359254 -33.487202,-70.361051 -33.487152,-70.364267 -33.485611,-70.368883 -33.484081,-70.370716 -33.483276,-70.37274 -33.482892,-70.376047 -33.482696,-70.377801 -33.483,-70.3793 -33.483083,-70.383007 -33.485321,-70.38625 -33.486293,-70.387532 -33.486435,-70.388508 -33.486706,-70.390735 -33.488266,-70.393016 -33.490288,-70.393724 -33.490666,-70.394115 -33.490644,-70.395634 -33.490052,-70.396438 -33.489875,-70.398505 -33.489736,-70.401396 -33.48996,-70.402976 -33.489528,-70.40409 -33.48907,-70.405343 -33.488152,-70.406449 -33.487675,-70.407077 -33.487239,-70.409345 -33.486387,-70.412413 -33.4846,-70.413912 -33.484002,-70.415668 -33.483077,-70.419134 -33.481899,-70.41954 -33.4819,-70.424756 -33.483062,-70.42592 -33.483425,-70.427768 -33.484218,-70.428488 -33.484335,-70.429174 -33.484045,-70.429375 -33.483778,-70.429216 -33.48265,-70.429316 -33.482235,-70.429642 -33.481959,-70.430104 -33.481782,-70.431593 -33.481819,-70.434416 -33.48097,-70.434164 -33.480744,-70.434014 -33.48027,-70.433973 -33.477772,-70.433404 -33.473377,-70.433527 -33.472245,-70.435324 -33.46931,-70.435445 -33.468059,-70.434632 -33.466106,-70.434126 -33.465517,-70.433261 -33.464694,-70.431613 -33.463761,-70.430687 -33.463534,-70.429601 -33.462238,-70.428422 -33.459575,-70.428114 -33.458151,-70.428366 -33.456185,-70.429181 -33.453975,-70.428648 -33.45172,-70.428897 -33.449636,-70.429377 -33.448619,-70.431469 -33.446335,-70.432151 -33.444721,-70.432137 -33.443828,-70.431524 -33.441099,-70.431002 -33.439559,-70.430918 -33.438727,-70.432211 -33.435381,-70.433658 -33.432807,-70.434017 -33.428758,-70.434985 -33.4272,-70.435547 -33.426896,-70.437382 -33.42628,-70.442822 -33.424968,-70.444869 -33.424349,-70.445993 -33.423682,-70.448726 -33.421687,-70.450053 -33.420422,-70.451524 -33.419275,-70.453055 -33.417532,-70.453535 -33.416515,-70.45405 -33.409133,-70.453757 -33.408542,-70.453732 -33.407055,-70.453421 -33.405452,-70.453227 -33.402302,-70.453418 -33.400991,-70.453401 -33.39998,-70.454235 -33.398959,-70.454492 -33.39735,-70.454914 -33.397107,-70.456544 -33.397088,-70.459372 -33.396579,-70.460572 -33.396208,-70.461697 -33.39566,-70.462826 -33.395349,-70.464809 -33.395147,-70.467432 -33.395116,-70.46941 -33.394676,-70.471682 -33.394828,-70.473454 -33.394807,-70.474088 -33.394561,-70.477134 -33.394347,-70.477551 -33.393866,-70.477159 -33.39167,-70.477295 -33.391311,-70.478485 -33.390405,-70.479176 -33.389326,-70.479308 -33.388729,-70.479789 -33.387831,-70.480122 -33.386578,-70.480037 -33.385747,-70.479523 -33.384682,-70.479584 -33.384086,-70.47993 -33.383606,-70.481053 -33.382939,-70.482029 -33.381975,-70.48293 -33.380715,-70.483612 -33.379161,-70.483731 -33.377791,-70.483502 -33.376842,-70.482411 -33.37519,-70.482252 -33.37418,-70.481307 -33.372824,-70.481357 -33.371574,-70.480996 -33.371221,-70.478713 -33.370356,-70.477235 -33.369503,-70.475929 -33.369065,-70.475475 -33.36878,-70.47553 -33.36842,-70.476532 -33.367381,-70.478502 -33.366314,-70.480877 -33.365636,-70.482049 -33.365057,-70.483421 -33.364831,-70.484175 -33.364317,-70.484655 -33.364302,-70.485722 -33.364542,-70.48849 -33.364712,-70.489764 -33.364509,-70.491287 -33.364468,-70.492776 -33.36462,-70.493636 -33.365024,-70.494117 -33.365361,-70.495237 -33.366727,-70.495699 -33.366956,-70.499275 -33.367159,-70.504398 -33.369557,-70.505327 -33.369872,-70.506072 -33.370038,-70.508572 -33.370264,-70.512635 -33.370999,-70.515911 -33.372023,-70.517609 -33.372706,-70.518496 -33.371378,-70.519471 -33.370365,-70.522401 -33.369908,-70.523664 -33.36945,-70.524864 -33.369496,-70.527538 -33.370187,-70.530326 -33.370603,-70.534227 -33.370451,-70.539584 -33.370524,-70.540618 -33.370267,-70.541184 -33.370069,-70.544846 -33.366118,-70.546905 -33.364803,-70.547719 -33.363879,-70.548666 -33.36169,-70.548904 -33.360469,-70.550335 -33.359275,-70.552772 -33.359201,-70.554841 -33.358871,-70.557421 -33.358882,-70.560257 -33.358524,-70.564143 -33.357604,-70.564801 -33.357248,-70.566106 -33.355977,-70.567592 -33.355471,-70.570253 -33.355716,-70.571545 -33.355978,-70.572126 -33.355971,-70.57287 -33.355787,-70.573405 -33.355502,-70.575395 -33.353072,-70.576134 -33.35261,-70.577164 -33.352179,-70.577827 -33.352066,-70.58015 -33.351967,-70.581343 -33.351359,-70.583115 -33.350675,-70.588108 -33.346709,-70.588879 -33.345758,-70.590267 -33.342152,-70.590609 -33.34044,-70.590929 -33.339739,-70.591417 -33.33921,-70.592403 -33.338675,-70.594228 -33.338582,-70.594972 -33.338398,-70.59534 -33.338115,-70.596093 -33.337059,-70.595942 -33.336759,-70.594903 -33.336366,-70.594199 -33.335634,-70.593858 -33.335041,-70.593602 -33.333834,-70.594074 -33.33181,-70.595409 -33.330524,-70.59524 -33.329671,-70.595604 -33.328752,-70.596439 -33.327939,-70.596868 -33.327819,-70.597201 -33.32752,-70.597544 -33.327001,-70.598091 -33.325601,-70.599018 -33.32399,-70.59957 -33.322501,-70.599975 -33.321803,-70.600227 -33.321015,-70.600402 -33.319643,-70.600123 -33.317813,-70.600287 -33.316661,-70.601578 -33.315198,-70.602069 -33.313837,-70.603265 -33.313213,-70.603604 -33.312783,-70.603994 -33.311329,-70.604171 -33.310979,-70.604555 -33.310677,-70.604303 -33.310448,-70.603726 -33.310337,-70.602903 -33.309867,-70.60225 -33.309177,-70.601712 -33.308311,-70.600792 -33.307657,-70.600059 -33.3075,-70.597251 -33.308643,-70.596612 -33.308711,-70.596204 -33.308426,-70.595701 -33.306854,-70.593878 -33.305235,-70.591557 -33.304045,-70.591256 -33.303723,-70.590971 -33.303087,-70.59107 -33.302158,-70.591692 -33.301383,-70.592722 -33.300888,-70.593006 -33.300497,-70.593083 -33.300009,-70.592892 -33.299606,-70.592384 -33.299187,-70.589969 -33.297768,-70.588241 -33.296373,-70.58757 -33.296038,-70.585685 -33.29566,-70.584508 -33.294862,-70.584216 -33.294365,-70.583357 -33.293578,-70.581189 -33.292523,-70.57924 -33.292363,-70.578723 -33.292124,-70.576249 -33.290838,-70.575176 -33.290088,-70.574521 -33.289443,-70.574311 -33.288368,-70.574582 -33.287179,-70.574456 -33.286553,-70.573423 -33.285007,-70.573138 -33.284376,-70.573139 -33.283308,-70.572957 -33.282725,-70.572203 -33.281941,-70.571612 -33.281078,-70.570735 -33.278556,-70.570764 -33.27798,-70.571328 -33.277289,-70.571624 -33.276677,-70.572828 -33.275874,-70.572851 -33.275433,-70.572258 -33.27461,-70.57194 -33.273576,-70.572075 -33.273004,-70.573061 -33.272328,-70.573291 -33.27194,-70.57321 -33.270423,-70.573397 -33.269854,-70.573478 -33.268257,-70.573836 -33.266405,-70.573564 -33.265508,-70.573322 -33.265054,-70.572296 -33.26444,-70.571501 -33.263435,-70.569571 -33.261857,-70.568279 -33.259189,-70.568425 -33.258703,-70.568127 -33.257175,-70.567476 -33.256467,-70.566145 -33.255635,-70.565281 -33.255447,-70.564132 -33.254726,-70.562763 -33.253415,-70.561283 -33.253047,-70.56038 -33.252389,-70.56009 -33.251955,-70.559865 -33.251478,-70.559956 -33.250905,-70.560429 -33.250188,-70.561404 -33.249434,-70.561952 -33.248459,-70.561973 -33.24804,-70.56165 -33.247029,-70.560619 -33.245213,-70.558889 -33.243628,-70.558292 -33.241877,-70.557996 -33.241551,-70.556818 -33.241406,-70.555994 -33.241637,-70.553861 -33.241876,-70.551296 -33.241992,-70.550186 -33.241745,-70.549085 -33.241286,-70.546285 -33.241132,-70.545242 -33.240779,-70.5447 -33.240395,-70.543915 -33.239146,-70.543378 -33.238816,-70.542457 -33.238783,-70.541523 -33.239006,-70.53911 -33.239284,-70.537101 -33.24009,-70.536423 -33.240116,-70.53453 -33.23984,-70.532714 -33.239261,-70.531427 -33.239161,-70.528768 -33.23943,-70.526881 -33.239051,-70.524911 -33.239084,-70.524244 -33.238902,-70.52215 -33.237741,-70.522054 -33.23722,-70.52166 -33.236485,-70.521193 -33.236,-70.519759 -33.235173,-70.518825 -33.234211,-70.518079 -33.233149,-70.51743 -33.232612,-70.515641 -33.231511,-70.515235 -33.231032,-70.51492 -33.229985,-70.514959 -33.229212,-70.514747 -33.228533,-70.513709 -33.227203,-70.513115 -33.225578,-70.513213 -33.224861,-70.513938 -33.222711,-70.51383 -33.221207,-70.513552 -33.22063,-70.513021 -33.220196,-70.510346 -33.219581,-70.509748 -33.219254,-70.507607 -33.219018,-70.506802 -33.219147,-70.505232 -33.219761,-70.504173 -33.220034,-70.502198 -33.220169,-70.501257 -33.220545,-70.500208 -33.220611,-70.499236 -33.220368,-70.496217 -33.219277,-70.495504 -33.218787,-70.494661 -33.218446,-70.493869 -33.218314,-70.492761 -33.218327,-70.490391 -33.218962,-70.48654 -33.218516,-70.484845 -33.217986,-70.483308 -33.217984,-70.480762 -33.218463,-70.478787 -33.218599,-70.476914 -33.219152,-70.475465 -33.21982,-70.474592 -33.220049,-70.473201 -33.219584,-70.472558 -33.218939,-70.471197 -33.217908,-70.470159 -33.216577,-70.470132 -33.215905,-70.470479 -33.215143,-70.470506 -33.214626,-70.46994 -33.212488,-70.469913 -33.211816,-70.470212 -33.210791,-70.470086 -33.209651,-70.46856 -33.20706,-70.466307 -33.205428,-70.465609 -33.204678,-70.465157 -33.203886,-70.465005 -33.203264,-70.465248 -33.202133,-70.465755 -33.201841,-70.466683 -33.201722,-70.467812 -33.201299,-70.467961 -33.200786,-70.467962 -33.199588,-70.467618 -33.197923,-70.467695 -33.196425,-70.46754 -33.195852,-70.466801 -33.194686,-70.466267 -33.194306,-70.465339 -33.193236,-70.461521 -33.19098,-70.459819 -33.189418,-70.459421 -33.188781,-70.459498 -33.187289,-70.459843 -33.186576,-70.459955 -33.185598,-70.459531 -33.183101,-70.459512 -33.182272,-70.460069 -33.181004,-70.460978 -33.180055,-70.462192 -33.179172,-70.46252 -33.178769,-70.462608 -33.178255,-70.462272 -33.177621,-70.461146 -33.176805,-70.459591 -33.175973,-70.457404 -33.17429,-70.453832 -33.172042,-70.45355 -33.171563,-70.453702 -33.171002,-70.455054 -33.169812,-70.4551 -33.168936,-70.454649 -33.168144,-70.45407 -33.167448,-70.451947 -33.165717,-70.451563 -33.164825,-70.450936 -33.163874,-70.450523 -33.163548,-70.448425 -33.162534,-70.446721 -33.161026,-70.446121 -33.160747,-70.444825 -33.159664,-70.44448 -33.159187,-70.444443 -33.158722,-70.44502 -33.157085,-70.444923 -33.156569,-70.444315 -33.155253,-70.443393 -33.15408,-70.442911 -33.15272,-70.441452 -33.150032,-70.441242 -33.149353,-70.441223 -33.148524,-70.441503 -33.147863,-70.441468 -33.147343,-70.439991 -33.146204,-70.437891 -33.145248,-70.436712 -33.144273,-70.436129 -33.142495,-70.434561 -33.139546,-70.433927 -33.137558,-70.432826 -33.136279,-70.431443 -33.135711,-70.430563 -33.134903,-70.430443 -33.133656,-70.430225 -33.133135,-70.428341 -33.130376,-70.426987 -33.129241,-70.426091 -33.128744,-70.425307 -33.128454,-70.422986 -33.128215,-70.421837 -33.127862,-70.421373 -33.127327,-70.420931 -33.126383,-70.41882 -33.124445,-70.417869 -33.123838,-70.415984 -33.123462,-70.415203 -33.123123,-70.414412 -33.12299,-70.413604 -33.123168,-70.412559 -33.123178,-70.410747 -33.122594,-70.40971 -33.122452,-70.408971 -33.122488,-70.406897 -33.122204,-70.405852 -33.122219,-70.404919 -33.122441,-70.403314 -33.122589,-70.402152 -33.122492,-70.39998 -33.121741,-70.398503 -33.12179,-70.397957 -33.121666,-70.396958 -33.120805,-70.395226 -33.119858,-70.393468 -33.118243,-70.392863 -33.118068,-70.391812 -33.118182,-70.391149 -33.11795,-70.389915 -33.116873,-70.388658 -33.116259,-70.387144 -33.115838,-70.386375 -33.115292,-70.38536 -33.113551,-70.384476 -33.112847,-70.384255 -33.112371,-70.384202 -33.111027,-70.38387 -33.110343,-70.382874 -33.109428,-70.382096 -33.109034,-70.381365 -33.108904,-70.379095 -33.108873,-70.378229 -33.108994,-70.377627 -33.108765,-70.37626 -33.10789,-70.373573 -33.105726,-70.373163 -33.105809,-70.371485 -33.105736,-70.369095 -33.106744,-70.367893 -33.106818,-70.366585 -33.107109,-70.365384 -33.107214,-70.361333 -33.106982,-70.358646 -33.106475,-70.357362 -33.105936,-70.355498 -33.10565,-70.353522 -33.10515,-70.350932 -33.105086,-70.35042 -33.104969,-70.34829 -33.103949,-70.346154 -33.103741,-70.345385 -33.103504,-70.344981 -33.103325,-70.343283 -33.101932,-70.343161 -33.101104,-70.343347 -33.098955,-70.343219 -33.097729,-70.342844 -33.096996,-70.341271 -33.096645,-70.338752 -33.096427,-70.337333 -33.096565,-70.333891 -33.097952,-70.331645 -33.100139,-70.330608 -33.101469,-70.330068 -33.101874,-70.329488 -33.102095,-70.328686 -33.102134,-70.324967 -33.102051,-70.323474 -33.102159,-70.322565 -33.102353,-70.320685 -33.103416,-70.320545 -33.103755,-70.320592 -33.105702,-70.320005 -33.107887,-70.3194 -33.108906,-70.318208 -33.109624,-70.316281 -33.109952,-70.314858 -33.109875,-70.313027 -33.109372,-70.312291 -33.108889,-70.311484 -33.10856,-70.311081 -33.108442,-70.310481 -33.108525,-70.309611 -33.108841,-70.307414 -33.110674,-70.30373 -33.113044,-70.302201 -33.113214,-70.300811 -33.112891,-70.299917 -33.112854,-70.299645 -33.114176,-70.29846 -33.115385,-70.298318 -33.115694,-70.298144 -33.116217,-70.298299 -33.11686,-70.298242 -33.117934,-70.297926 -33.118797,-70.297097 -33.119419,-70.296883 -33.119728,-70.297006 -33.123132,-70.296111 -33.12552,-70.295398 -33.126632,-70.293959 -33.127997,-70.292956 -33.129173,-70.292308 -33.129732,-70.290825 -33.130576,-70.287944 -33.131848,-70.286889 -33.131982,-70.286268 -33.131958,-70.284914 -33.131634,-70.284039 -33.131643,-70.2817 -33.131299,-70.278675 -33.131391,-70.274129 -33.131024,-70.27289 -33.131067,-70.271913 -33.131599,-70.270942 -33.132499,-70.270693 -33.132992,-70.27031 -33.134193,-70.269846 -33.134934,-70.26961 -33.136286,-70.269902 -33.142619,-70.270659 -33.144544,-70.27145 -33.147558,-70.271359 -33.148787,-70.271079 -33.149649,-70.271094 -33.15063,-70.27133 -33.151855,-70.271055 -33.154297,-70.27088 -33.15479,-70.269336 -33.156463,-70.268993 -33.158031,-70.269273 -33.160989,-70.268394 -33.163299,-70.267861 -33.164286,-70.26743 -33.164751,-70.266707 -33.165188,-70.265662 -33.166088,-70.265162 -33.16686,-70.265192 -33.172736,-70.265082 -33.173949,-70.265444 -33.176277,-70.265705 -33.176673,-70.266583 -33.179364,-70.267033 -33.18025,-70.266924 -33.181524,-70.266277 -33.182236,-70.264759 -33.183203,-70.264178 -33.183454,-70.263087 -33.18368,-70.260583 -33.184657,-70.258217 -33.185049,-70.254204 -33.18512,-70.25355 -33.185311,-70.252827 -33.185778,-70.251792 -33.186111,-70.249787 -33.186254,-70.248665 -33.186879,-70.246807 -33.187112,-70.245493 -33.187125,-70.245168 -33.187374,-70.244478 -33.187565,-70.244149 -33.187568,-70.243891 -33.187387,-70.243731 -33.186997,-70.243014 -33.187399,-70.242654 -33.188069,-70.242354 -33.189539,-70.241624 -33.190777,-70.24016 -33.19172,-70.239828 -33.192154,-70.239753 -33.193524,-70.240099 -33.195285,-70.240197 -33.196734,-70.23982 -33.197981,-70.237987 -33.200847,-70.237326 -33.201637,-70.236453 -33.20227,-70.235591 -33.202683,-70.234473 -33.202937,-70.231991 -33.203103,-70.23114 -33.203331,-70.230725 -33.203649,-70.228081 -33.207596,-70.226153 -33.211381,-70.223738 -33.213554,-70.22154 -33.214991,-70.220359 -33.215577,-70.218158 -33.21705,-70.217718 -33.217853,-70.217642 -33.220854,-70.217375 -33.222114)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Lo Espejo', ST_GeomFromText('MULTIPOLYGON(((-70.694105 -33.502432,-70.682676 -33.506355,-70.678521 -33.508173,-70.678134 -33.508296,-70.676671 -33.508366,-70.671231 -33.51069,-70.675097 -33.519335,-70.677024 -33.523147,-70.685764 -33.538974,-70.70674 -33.531225,-70.706233 -33.525378,-70.706003 -33.524131,-70.69689 -33.505671,-70.695409 -33.502434,-70.694603 -33.502299,-70.694105 -33.502432)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Lo Prado', ST_GeomFromText('MULTIPOLYGON(((-70.705586 -33.45716,-70.710416 -33.458291,-70.712957 -33.458445,-70.738929 -33.453442,-70.739081 -33.452634,-70.739446 -33.446634,-70.740638 -33.445589,-70.74048 -33.444769,-70.740526 -33.440825,-70.740804 -33.43639,-70.734734 -33.436449,-70.73021 -33.436253,-70.72894 -33.43637,-70.727154 -33.437125,-70.724208 -33.437687,-70.723666 -33.438566,-70.722406 -33.438934,-70.721462 -33.43663,-70.710978 -33.438103,-70.70707 -33.438055,-70.707347 -33.442001,-70.707263 -33.447449,-70.706815 -33.450801,-70.706235 -33.452369,-70.705586 -33.45716)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Macul', ST_GeomFromText('MULTIPOLYGON(((-70.57682 -33.470266,-70.579959 -33.485574,-70.580585 -33.489216,-70.580844 -33.489858,-70.580775 -33.489989,-70.587262 -33.500311,-70.589534 -33.50609,-70.590003 -33.510157,-70.591987 -33.50983,-70.601892 -33.509038,-70.610634 -33.508415,-70.613664 -33.508352,-70.614039 -33.507798,-70.614166 -33.507314,-70.61481 -33.503883,-70.618488 -33.487526,-70.619896 -33.486086,-70.620297 -33.485375,-70.623 -33.474931,-70.596944 -33.473639,-70.596533 -33.473535,-70.595984 -33.473664,-70.592103 -33.473881,-70.587491 -33.474401,-70.587234 -33.474332,-70.586877 -33.473903,-70.586456 -33.473755,-70.584339 -33.473519,-70.583584 -33.47326,-70.577294 -33.470028,-70.57682 -33.470266)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Maipú', ST_GeomFromText('MULTIPOLYGON(((-70.765052 -33.459258,-70.764938 -33.45926,-70.764744 -33.459776,-70.763462 -33.463821,-70.737916 -33.468453,-70.73737 -33.468709,-70.737035 -33.471472,-70.733805 -33.469624,-70.722781 -33.473007,-70.722627 -33.473317,-70.722231 -33.473486,-70.723156 -33.477846,-70.7233 -33.479199,-70.723735 -33.480466,-70.724522 -33.481494,-70.724673 -33.48268,-70.725811 -33.482321,-70.726631 -33.482277,-70.728099 -33.483305,-70.72857 -33.483397,-70.729469 -33.483319,-70.730282 -33.482914,-70.731457 -33.482758,-70.731548 -33.494907,-70.732237 -33.495329,-70.733337 -33.496376,-70.733924 -33.497354,-70.740087 -33.510123,-70.733927 -33.509764,-70.723337 -33.510036,-70.718523 -33.514083,-70.719856 -33.51613,-70.723916 -33.520757,-70.732826 -33.531864,-70.743819 -33.544531,-70.763377 -33.566433,-70.767418 -33.571961,-70.769851 -33.571603,-70.773136 -33.570856,-70.778611 -33.569189,-70.783186 -33.568082,-70.78379 -33.56806,-70.785559 -33.567432,-70.78871 -33.564911,-70.798677 -33.556222,-70.799816 -33.554946,-70.804643 -33.550945,-70.815989 -33.54372,-70.813727 -33.541299,-70.810918 -33.539494,-70.808511 -33.538428,-70.806088 -33.536595,-70.805585 -33.535911,-70.805657 -33.534962,-70.805547 -33.534094,-70.8048 -33.533464,-70.804203 -33.532654,-70.804164 -33.532245,-70.804459 -33.530775,-70.805248 -33.53009,-70.807556 -33.529459,-70.807816 -33.529081,-70.807845 -33.528333,-70.8089 -33.52879,-70.810852 -33.530137,-70.812888 -33.530972,-70.813698 -33.53155,-70.814037 -33.532017,-70.814465 -33.533426,-70.815184 -33.534162,-70.816184 -33.534816,-70.816716 -33.535555,-70.817648 -33.537467,-70.817984 -33.537816,-70.818647 -33.538121,-70.819538 -33.538069,-70.821029 -33.537536,-70.823142 -33.537544,-70.824122 -33.537254,-70.825292 -33.537119,-70.825799 -33.53664,-70.827197 -33.536187,-70.827761 -33.536218,-70.828711 -33.536715,-70.829227 -33.536707,-70.830572 -33.53594,-70.832578 -33.53536,-70.833564 -33.535346,-70.835658 -33.534489,-70.83655 -33.534476,-70.837492 -33.534619,-70.837871 -33.53481,-70.839658 -33.534941,-70.840266 -33.534853,-70.842085 -33.534276,-70.843116 -33.534182,-70.845996 -33.534964,-70.847281 -33.53581,-70.849406 -33.536368,-70.850789 -33.537409,-70.851737 -33.537827,-70.852018 -33.537784,-70.85225 -33.537662,-70.852278 -33.536797,-70.852636 -33.535966,-70.852912 -33.535687,-70.854051 -33.535195,-70.854605 -33.534742,-70.856228 -33.533164,-70.85797 -33.530974,-70.858888 -33.530516,-70.86001 -33.530333,-70.861869 -33.530527,-70.863268 -33.530839,-70.865651 -33.530748,-70.867921 -33.531546,-70.869777 -33.531573,-70.870916 -33.532166,-70.871322 -33.532549,-70.871723 -33.532709,-70.872385 -33.532699,-70.8739 -33.532288,-70.875355 -33.532155,-70.87654 -33.531804,-70.878106 -33.53067,-70.878762 -33.530383,-70.880214 -33.530139,-70.881327 -33.529512,-70.881855 -33.529393,-70.883421 -33.528314,-70.88395 -33.528251,-70.884682 -33.528406,-70.885708 -33.528335,-70.886629 -33.528044,-70.888261 -33.526909,-70.888648 -33.526459,-70.889099 -33.525842,-70.889473 -33.524782,-70.8903 -33.523215,-70.890756 -33.52282,-70.891871 -33.522304,-70.892257 -33.521798,-70.892442 -33.521185,-70.892358 -33.520354,-70.892748 -33.520015,-70.893208 -33.519842,-70.893809 -33.520054,-70.894931 -33.519871,-70.895516 -33.519362,-70.897549 -33.518388,-70.898719 -33.517371,-70.901032 -33.514062,-70.901948 -33.513548,-70.904948 -33.511394,-70.906002 -33.511155,-70.909809 -33.509543,-70.910535 -33.509421,-70.912129 -33.509618,-70.912864 -33.509884,-70.91414 -33.510697,-70.914872 -33.510852,-70.91765 -33.510643,-70.918979 -33.510844,-70.920319 -33.511545,-70.920982 -33.511534,-70.921701 -33.511135,-70.923116 -33.509226,-70.924104 -33.508933,-70.926419 -33.508786,-70.92754 -33.508547,-70.928064 -33.508317,-70.929099 -33.507191,-70.930062 -33.505789,-70.930179 -33.505121,-70.930047 -33.502127,-70.929755 -33.50091,-70.928856 -33.499204,-70.92831 -33.498491,-70.927102 -33.497789,-70.926495 -33.497299,-70.926152 -33.496749,-70.925915 -33.495033,-70.925698 -33.494204,-70.925143 -33.493047,-70.925133 -33.492603,-70.924222 -33.490342,-70.923542 -33.489521,-70.921997 -33.488546,-70.921195 -33.488225,-70.91814 -33.487829,-70.916093 -33.487705,-70.915168 -33.48748,-70.91393 -33.486961,-70.913275 -33.486384,-70.912363 -33.484734,-70.91165 -33.484206,-70.910825 -33.483876,-70.908888 -33.483417,-70.906073 -33.482922,-70.894996 -33.478491,-70.891949 -33.478048,-70.889671 -33.478034,-70.888449 -33.478248,-70.885823 -33.478337,-70.883716 -33.478125,-70.879774 -33.476814,-70.878077 -33.476644,-70.876736 -33.476762,-70.874879 -33.477329,-70.87168 -33.477915,-70.870173 -33.478477,-70.862832 -33.479321,-70.860158 -33.4799,-70.858525 -33.480022,-70.855777 -33.479868,-70.849528 -33.479912,-70.848763 -33.47963,-70.848347 -33.479294,-70.847974 -33.478222,-70.847943 -33.476803,-70.843857 -33.471382,-70.843358 -33.469873,-70.842513 -33.468564,-70.842145 -33.467737,-70.840668 -33.466927,-70.839731 -33.466843,-70.83775 -33.467019,-70.834943 -33.466865,-70.832535 -33.466215,-70.830837 -33.465996,-70.829194 -33.465629,-70.82677 -33.466986,-70.820988 -33.466973,-70.817011 -33.466689,-70.814545 -33.46604,-70.813539 -33.465418,-70.809742 -33.462537,-70.808088 -33.461631,-70.80645 -33.460978,-70.805002 -33.462357,-70.804705 -33.463071,-70.796626 -33.463134,-70.796525 -33.462921,-70.796087 -33.462783,-70.796661 -33.460441,-70.782918 -33.462673,-70.780515 -33.462642,-70.778597 -33.463075,-70.777832 -33.462896,-70.777196 -33.462896,-70.775809 -33.458211,-70.765052 -33.459258)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Ñuñoa', ST_GeomFromText('MULTIPOLYGON(((-70.576809 -33.470236,-70.577294 -33.470028,-70.583584 -33.47326,-70.584339 -33.473519,-70.586456 -33.473755,-70.586877 -33.473903,-70.587234 -33.474332,-70.587491 -33.474401,-70.592103 -33.473881,-70.595984 -33.473664,-70.596533 -33.473535,-70.596944 -33.473639,-70.623 -33.474931,-70.624347 -33.470162,-70.625762 -33.469206,-70.626053 -33.468832,-70.631527 -33.449836,-70.618765 -33.447266,-70.618432 -33.448377,-70.613744 -33.447566,-70.613891 -33.446833,-70.611212 -33.44644,-70.608765 -33.445744,-70.604371 -33.445177,-70.599183 -33.444679,-70.599137 -33.444923,-70.597953 -33.444839,-70.596106 -33.44599,-70.592793 -33.447772,-70.591173 -33.445741,-70.587176 -33.439431,-70.582242 -33.433776,-70.578745 -33.435753,-70.575831 -33.436752,-70.573608 -33.437936,-70.573351 -33.438607,-70.57231 -33.443903,-70.570902 -33.452663,-70.570811 -33.453509,-70.572401 -33.458968,-70.57225 -33.459014,-70.572592 -33.460035,-70.57491 -33.465335,-70.576809 -33.470236)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Padre Hurtado', ST_GeomFromText('MULTIPOLYGON(((-70.849466 -33.576865,-70.857171 -33.575625,-70.863389 -33.575266,-70.863508 -33.575936,-70.867793 -33.575776,-70.868393 -33.575445,-70.87499 -33.581235,-70.878565 -33.583632,-70.881382 -33.580705,-70.882623 -33.581448,-70.88326 -33.581505,-70.884012 -33.581394,-70.886351 -33.583053,-70.887724 -33.581292,-70.889267 -33.582667,-70.8895 -33.583002,-70.889982 -33.584502,-70.890347 -33.584722,-70.891251 -33.584897,-70.891662 -33.585154,-70.892332 -33.585893,-70.892635 -33.587168,-70.89287 -33.589494,-70.893634 -33.589909,-70.895918 -33.589012,-70.897276 -33.588172,-70.898827 -33.587739,-70.904288 -33.587091,-70.90636 -33.58656,-70.908068 -33.586398,-70.909637 -33.586374,-70.910417 -33.586562,-70.911765 -33.587246,-70.912525 -33.587334,-70.914064 -33.587119,-70.914791 -33.586873,-70.915481 -33.586337,-70.916235 -33.586033,-70.917727 -33.585772,-70.920053 -33.585587,-70.921593 -33.585881,-70.922258 -33.586399,-70.92356 -33.587023,-70.925791 -33.587205,-70.929264 -33.588716,-70.930019 -33.588822,-70.933091 -33.588351,-70.93455 -33.588322,-70.935369 -33.588115,-70.935203 -33.587024,-70.935702 -33.583819,-70.936647 -33.582755,-70.93732 -33.582259,-70.937001 -33.580745,-70.936526 -33.579893,-70.936339 -33.579181,-70.936359 -33.57751,-70.937077 -33.576449,-70.938027 -33.575623,-70.939037 -33.574891,-70.942133 -33.573125,-70.943309 -33.5722,-70.946301 -33.568335,-70.947539 -33.567648,-70.947986 -33.567259,-70.94878 -33.564527,-70.948626 -33.562764,-70.948194 -33.561037,-70.948432 -33.560649,-70.947122 -33.560361,-70.945383 -33.559746,-70.942698 -33.558311,-70.942977 -33.557995,-70.942832 -33.557752,-70.941481 -33.556649,-70.939768 -33.555687,-70.938055 -33.555185,-70.937584 -33.55471,-70.937118 -33.553104,-70.936558 -33.552067,-70.935803 -33.551245,-70.93524 -33.551204,-70.932986 -33.550423,-70.931997 -33.548998,-70.931165 -33.547304,-70.930222 -33.54698,-70.929328 -33.546288,-70.929071 -33.544581,-70.92861 -33.542868,-70.928565 -33.540942,-70.927822 -33.539503,-70.926514 -33.53745,-70.926405 -33.536493,-70.926878 -33.534831,-70.926857 -33.53387,-70.925799 -33.532178,-70.924989 -33.530108,-70.924499 -33.52814,-70.924483 -33.527447,-70.924143 -33.526491,-70.923749 -33.525963,-70.923013 -33.524373,-70.92263 -33.521495,-70.922807 -33.517969,-70.922601 -33.517278,-70.922204 -33.516644,-70.921095 -33.515486,-70.92006 -33.514808,-70.919794 -33.514278,-70.919651 -33.513586,-70.919826 -33.512614,-70.919737 -33.511259,-70.918979 -33.510844,-70.91765 -33.510643,-70.914872 -33.510852,-70.91414 -33.510697,-70.912864 -33.509884,-70.912129 -33.509618,-70.910535 -33.509421,-70.909809 -33.509543,-70.906002 -33.511155,-70.904948 -33.511394,-70.901948 -33.513548,-70.901032 -33.514062,-70.898719 -33.517371,-70.897549 -33.518388,-70.895516 -33.519362,-70.894931 -33.519871,-70.893809 -33.520054,-70.893208 -33.519842,-70.892748 -33.520015,-70.892358 -33.520354,-70.892442 -33.521185,-70.892257 -33.521798,-70.891871 -33.522304,-70.890756 -33.52282,-70.8903 -33.523215,-70.889473 -33.524782,-70.889099 -33.525842,-70.888648 -33.526459,-70.888261 -33.526909,-70.886629 -33.528044,-70.885708 -33.528335,-70.884682 -33.528406,-70.88395 -33.528251,-70.883421 -33.528314,-70.881855 -33.529393,-70.881327 -33.529512,-70.880214 -33.530139,-70.878762 -33.530383,-70.878106 -33.53067,-70.87654 -33.531804,-70.875355 -33.532155,-70.8739 -33.532288,-70.872385 -33.532699,-70.871723 -33.532709,-70.871322 -33.532549,-70.870916 -33.532166,-70.869777 -33.531573,-70.867921 -33.531546,-70.865651 -33.530748,-70.863268 -33.530839,-70.861869 -33.530527,-70.86001 -33.530333,-70.858888 -33.530516,-70.85797 -33.530974,-70.856228 -33.533164,-70.854605 -33.534742,-70.854051 -33.535195,-70.852912 -33.535687,-70.852636 -33.535966,-70.852278 -33.536797,-70.85225 -33.537662,-70.851737 -33.537827,-70.850789 -33.537409,-70.849406 -33.536368,-70.847281 -33.53581,-70.845996 -33.534964,-70.843116 -33.534182,-70.842085 -33.534276,-70.840266 -33.534853,-70.839658 -33.534941,-70.837871 -33.53481,-70.837492 -33.534619,-70.83655 -33.534476,-70.835658 -33.534489,-70.833564 -33.535346,-70.832578 -33.53536,-70.830572 -33.53594,-70.829227 -33.536707,-70.828711 -33.536715,-70.827761 -33.536218,-70.827197 -33.536187,-70.825799 -33.53664,-70.825292 -33.537119,-70.824122 -33.537254,-70.823142 -33.537544,-70.821029 -33.537536,-70.819538 -33.538069,-70.818647 -33.538121,-70.817984 -33.537816,-70.817648 -33.537467,-70.816716 -33.535555,-70.816184 -33.534816,-70.815184 -33.534162,-70.814465 -33.533426,-70.814037 -33.532017,-70.813698 -33.53155,-70.812888 -33.530972,-70.810852 -33.530137,-70.8089 -33.52879,-70.807845 -33.528333,-70.807816 -33.529081,-70.807556 -33.529459,-70.805248 -33.53009,-70.804459 -33.530775,-70.804164 -33.532245,-70.804203 -33.532654,-70.8048 -33.533464,-70.805547 -33.534094,-70.805657 -33.534962,-70.805585 -33.535911,-70.806088 -33.536595,-70.808511 -33.538428,-70.810918 -33.539494,-70.813727 -33.541299,-70.815989 -33.54372,-70.804643 -33.550945,-70.799816 -33.554946,-70.798677 -33.556222,-70.78871 -33.564911,-70.785559 -33.567432,-70.78379 -33.56806,-70.783186 -33.568082,-70.778664 -33.569181,-70.778843 -33.569153,-70.788667 -33.578294,-70.79089 -33.57723,-70.798069 -33.573332,-70.803502 -33.582756,-70.805822 -33.58739,-70.806026 -33.588895,-70.806517 -33.589208,-70.80782 -33.592417,-70.808592 -33.593694,-70.81111 -33.596199,-70.814179 -33.593539,-70.816824 -33.595857,-70.819086 -33.598617,-70.835021 -33.585688,-70.832111 -33.58359,-70.833246 -33.582556,-70.833494 -33.582393,-70.834419 -33.582249,-70.838611 -33.5818,-70.84778 -33.581021,-70.849161 -33.578069,-70.849466 -33.576865)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Pedro Aguirre Cerda', ST_GeomFromText('MULTIPOLYGON(((-70.671231 -33.51069,-70.676671 -33.508366,-70.678134 -33.508296,-70.678521 -33.508173,-70.682676 -33.506355,-70.694105 -33.502432,-70.694603 -33.502299,-70.695409 -33.502434,-70.690968 -33.493243,-70.689649 -33.489879,-70.688169 -33.486827,-70.686137 -33.482058,-70.68563 -33.47978,-70.685556 -33.478616,-70.685696 -33.478111,-70.681322 -33.478363,-70.681344 -33.478554,-70.68119 -33.478464,-70.671682 -33.47847,-70.671728 -33.476387,-70.669514 -33.476175,-70.661063 -33.476125,-70.655067 -33.476725,-70.661748 -33.490279,-70.663424 -33.494482,-70.666086 -33.50044,-70.668648 -33.505235,-70.671231 -33.51069)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Peñalolén', ST_GeomFromText('MULTIPOLYGON(((-70.541708 -33.512531,-70.555078 -33.512081,-70.564706 -33.511448,-70.566434 -33.511637,-70.570663 -33.511366,-70.576158 -33.510763,-70.57993 -33.510642,-70.587101 -33.510043,-70.58818 -33.510293,-70.590003 -33.510157,-70.589534 -33.50609,-70.587262 -33.500311,-70.580775 -33.489989,-70.580844 -33.489858,-70.580585 -33.489216,-70.579959 -33.485574,-70.57682 -33.470266,-70.57225 -33.459014,-70.565197 -33.461575,-70.562347 -33.462482,-70.550899 -33.462639,-70.547614 -33.463224,-70.544171 -33.463659,-70.542268 -33.462869,-70.540351 -33.462963,-70.531423 -33.465447,-70.531246 -33.465439,-70.531007 -33.465044,-70.530563 -33.463748,-70.530305 -33.461695,-70.529882 -33.460111,-70.529539 -33.459452,-70.529549 -33.459142,-70.521402 -33.459599,-70.518204 -33.460011,-70.516039 -33.460038,-70.511486 -33.460341,-70.507116 -33.460842,-70.503685 -33.461094,-70.493726 -33.461567,-70.486947 -33.461752,-70.486486 -33.463196,-70.485793 -33.46386,-70.484317 -33.464435,-70.483544 -33.465002,-70.478803 -33.469123,-70.477499 -33.470647,-70.476738 -33.471935,-70.475045 -33.473594,-70.473576 -33.474661,-70.471986 -33.475434,-70.468854 -33.475307,-70.465726 -33.475409,-70.464049 -33.475691,-70.461705 -33.475883,-70.461121 -33.476054,-70.460076 -33.476755,-70.458534 -33.478084,-70.457217 -33.478886,-70.455943 -33.479885,-70.454392 -33.480756,-70.452112 -33.482454,-70.449972 -33.483168,-70.446874 -33.48504,-70.445863 -33.485412,-70.443949 -33.485599,-70.441652 -33.486281,-70.439153 -33.486605,-70.439025 -33.487111,-70.439047 -33.48842,-70.438773 -33.489077,-70.437939 -33.490158,-70.437901 -33.492155,-70.441301 -33.492041,-70.443954 -33.492498,-70.444585 -33.492679,-70.446079 -33.493526,-70.44734 -33.493811,-70.448288 -33.494214,-70.449059 -33.494731,-70.450098 -33.495169,-70.450782 -33.495838,-70.451097 -33.495909,-70.452485 -33.495743,-70.453652 -33.495842,-70.456026 -33.495664,-70.457721 -33.495118,-70.458741 -33.494429,-70.460665 -33.494144,-70.46169 -33.493756,-70.462 -33.493527,-70.462702 -33.492579,-70.463102 -33.492386,-70.464494 -33.49252,-70.46673 -33.492118,-70.467498 -33.492447,-70.467908 -33.492818,-70.46906 -33.494645,-70.469517 -33.495166,-70.469969 -33.495386,-70.470329 -33.495457,-70.471978 -33.494836,-70.472427 -33.494869,-70.473015 -33.495162,-70.476785 -33.495343,-70.477191 -33.495451,-70.478555 -33.496562,-70.480136 -33.497219,-70.480766 -33.497324,-70.481083 -33.497508,-70.481452 -33.498105,-70.482176 -33.498472,-70.48295 -33.499177,-70.48435 -33.499761,-70.484672 -33.500208,-70.484728 -33.500884,-70.485231 -33.501442,-70.485683 -33.501624,-70.488375 -33.501667,-70.488956 -33.501547,-70.489438 -33.50094,-70.489883 -33.500709,-70.490736 -33.500737,-70.491369 -33.50103,-70.491728 -33.501063,-70.49235 -33.500717,-70.492518 -33.500039,-70.492871 -33.499734,-70.493676 -33.499574,-70.495917 -33.499509,-70.496541 -33.499276,-70.498404 -33.498089,-70.499206 -33.497779,-70.499745 -33.49781,-70.50015 -33.497918,-70.500563 -33.498439,-70.500667 -33.499264,-70.500504 -33.500205,-70.500866 -33.500389,-70.502289 -33.499695,-70.502916 -33.499613,-70.504352 -33.499708,-70.506017 -33.499988,-70.509984 -33.50118,-70.512498 -33.501337,-70.51475 -33.501836,-70.516322 -33.502004,-70.517047 -33.502409,-70.517828 -33.503489,-70.51942 -33.504709,-70.522136 -33.506179,-70.524142 -33.507995,-70.52464 -33.50829,-70.526389 -33.508268,-70.528503 -33.508618,-70.537207 -33.511253,-70.538881 -33.512059,-70.541708 -33.512531)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Providencia', ST_GeomFromText('MULTIPOLYGON(((-70.584839 -33.431259,-70.583932 -33.432443,-70.582242 -33.433776,-70.587176 -33.439431,-70.591173 -33.445741,-70.592793 -33.447772,-70.596106 -33.44599,-70.597953 -33.444839,-70.599137 -33.444923,-70.599183 -33.444679,-70.604371 -33.445177,-70.608765 -33.445744,-70.611212 -33.44644,-70.613891 -33.446833,-70.613744 -33.447566,-70.618432 -33.448377,-70.618765 -33.447266,-70.631527 -33.449836,-70.635288 -33.436885,-70.635372 -33.435703,-70.636243 -33.430767,-70.636015 -33.429796,-70.636145 -33.429596,-70.635521 -33.429082,-70.635049 -33.428322,-70.634728 -33.426689,-70.634379 -33.425787,-70.632347 -33.421599,-70.630324 -33.420022,-70.629405 -33.419756,-70.627657 -33.419605,-70.627114 -33.419438,-70.625308 -33.418416,-70.622401 -33.416259,-70.620204 -33.414267,-70.619101 -33.413027,-70.617906 -33.411336,-70.616765 -33.410271,-70.614542 -33.409166,-70.60587 -33.409278,-70.606528 -33.410696,-70.607873 -33.415484,-70.604669 -33.417057,-70.602568 -33.417373,-70.601722 -33.417763,-70.601029 -33.418664,-70.599161 -33.420032,-70.597882 -33.420771,-70.595827 -33.422328,-70.58742 -33.428939,-70.584839 -33.431259)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Pudahuel', ST_GeomFromText('MULTIPOLYGON(((-70.789777 -33.360476,-70.784004 -33.364821,-70.779612 -33.3679,-70.774804 -33.37187,-70.77078 -33.37492,-70.768771 -33.376275,-70.763413 -33.378986,-70.758028 -33.382874,-70.756568 -33.38378,-70.764148 -33.389783,-70.782373 -33.405249,-70.782524 -33.406215,-70.782108 -33.416961,-70.781357 -33.417179,-70.781021 -33.417406,-70.780542 -33.418047,-70.779927 -33.419452,-70.779372 -33.420063,-70.778549 -33.420487,-70.777919 -33.421131,-70.777125 -33.423094,-70.776542 -33.423919,-70.775655 -33.424495,-70.772094 -33.425656,-70.769731 -33.425806,-70.768699 -33.426409,-70.767446 -33.42688,-70.767097 -33.426842,-70.766651 -33.425895,-70.764812 -33.426867,-70.762878 -33.427698,-70.7618 -33.427731,-70.760055 -33.427465,-70.756949 -33.427318,-70.75554 -33.427477,-70.754384 -33.428003,-70.752372 -33.42825,-70.750545 -33.429119,-70.746687 -33.429975,-70.74077 -33.4299,-70.740902 -33.43639,-70.740804 -33.43639,-70.740526 -33.440825,-70.74048 -33.444769,-70.740638 -33.445589,-70.739446 -33.446634,-70.739014 -33.453241,-70.738929 -33.453442,-70.731293 -33.454914,-70.731406 -33.468141,-70.737035 -33.471472,-70.73737 -33.468709,-70.737916 -33.468453,-70.763462 -33.463821,-70.764938 -33.45926,-70.775809 -33.458211,-70.777196 -33.462896,-70.777832 -33.462896,-70.778413 -33.463066,-70.779103 -33.463015,-70.780515 -33.462642,-70.782918 -33.462673,-70.796661 -33.460441,-70.796087 -33.462783,-70.796525 -33.462921,-70.796626 -33.463134,-70.804705 -33.463071,-70.805002 -33.462357,-70.80645 -33.460978,-70.808088 -33.461631,-70.809742 -33.462537,-70.813539 -33.465418,-70.814545 -33.46604,-70.817011 -33.466689,-70.820988 -33.466973,-70.82677 -33.466986,-70.829194 -33.465629,-70.830837 -33.465996,-70.832535 -33.466215,-70.834943 -33.466865,-70.83775 -33.467019,-70.839731 -33.466843,-70.840668 -33.466927,-70.841139 -33.467116,-70.842145 -33.467737,-70.842513 -33.468564,-70.843358 -33.469873,-70.843857 -33.471382,-70.847943 -33.476803,-70.847974 -33.478222,-70.848347 -33.479294,-70.848763 -33.47963,-70.849528 -33.479912,-70.855777 -33.479868,-70.858525 -33.480022,-70.860158 -33.4799,-70.862832 -33.479321,-70.870173 -33.478477,-70.87168 -33.477915,-70.874879 -33.477329,-70.876736 -33.476762,-70.878077 -33.476644,-70.879774 -33.476814,-70.883716 -33.478125,-70.885823 -33.478337,-70.888449 -33.478248,-70.889671 -33.478034,-70.891949 -33.478048,-70.894996 -33.478491,-70.906073 -33.482922,-70.908888 -33.483417,-70.910825 -33.483876,-70.91165 -33.484206,-70.912363 -33.484734,-70.913275 -33.486384,-70.91393 -33.486961,-70.915168 -33.48748,-70.916093 -33.487705,-70.91814 -33.487829,-70.921426 -33.488317,-70.921639 -33.48733,-70.926865 -33.48109,-70.929295 -33.477223,-70.93001 -33.476602,-70.932568 -33.475508,-70.933294 -33.475385,-70.93475 -33.475363,-70.935816 -33.475679,-70.936413 -33.475725,-70.937271 -33.475601,-70.93773 -33.475371,-70.938306 -33.474475,-70.938824 -33.473967,-70.941046 -33.472656,-70.941498 -33.47215,-70.942414 -33.471636,-70.943869 -33.471558,-70.946227 -33.470411,-70.947149 -33.47023,-70.948063 -33.469605,-70.948515 -33.469098,-70.948701 -33.468541,-70.948722 -33.466543,-70.948504 -33.465658,-70.948481 -33.46466,-70.948864 -33.463988,-70.950422 -33.462632,-70.950677 -33.462184,-70.950522 -33.461187,-70.949349 -33.459042,-70.949269 -33.458432,-70.949326 -33.458043,-70.949775 -33.45737,-70.949887 -33.45354,-70.950395 -33.452533,-70.951493 -33.45135,-70.953842 -33.449815,-70.954549 -33.448861,-70.954926 -33.447967,-70.955118 -33.444745,-70.954322 -33.441706,-70.95433 -33.438245,-70.954097 -33.437722,-70.953794 -33.437386,-70.953049 -33.437119,-70.950419 -33.436851,-70.949933 -33.43658,-70.949667 -33.436274,-70.949375 -33.434792,-70.948635 -33.433099,-70.948311 -33.431803,-70.948359 -33.427341,-70.94752 -33.424504,-70.947103 -33.422404,-70.947137 -33.418964,-70.946774 -33.417576,-70.946765 -33.417173,-70.94698 -33.41686,-70.94819 -33.416469,-70.948881 -33.415993,-70.951 -33.413265,-70.951443 -33.412967,-70.950802 -33.411111,-70.950535 -33.409651,-70.950238 -33.408844,-70.950121 -33.407763,-70.950474 -33.403752,-70.950847 -33.402922,-70.952027 -33.401559,-70.952263 -33.400066,-70.952015 -33.399405,-70.950434 -33.397434,-70.95041 -33.396735,-70.948936 -33.39247,-70.948746 -33.391761,-70.948862 -33.39021,-70.948314 -33.388596,-70.94832 -33.386306,-70.948025 -33.385833,-70.946583 -33.384864,-70.945006 -33.383113,-70.944415 -33.38212,-70.943662 -33.381511,-70.942 -33.380917,-70.939829 -33.380522,-70.936562 -33.37938,-70.933882 -33.379088,-70.933308 -33.378858,-70.931794 -33.377259,-70.931278 -33.377076,-70.929571 -33.377055,-70.928714 -33.376877,-70.927619 -33.376226,-70.92636 -33.375864,-70.925105 -33.375795,-70.923508 -33.375479,-70.922931 -33.375106,-70.922131 -33.374928,-70.921094 -33.374323,-70.91742 -33.372805,-70.916261 -33.371821,-70.915488 -33.370599,-70.914967 -33.370225,-70.913963 -33.369805,-70.912852 -33.369687,-70.911106 -33.369201,-70.910258 -33.36843,-70.909845 -33.368299,-70.908963 -33.36827,-70.907325 -33.36845,-70.903785 -33.370523,-70.901993 -33.371009,-70.90139 -33.371967,-70.899703 -33.373199,-70.89759 -33.373598,-70.895797 -33.374124,-70.894649 -33.374789,-70.892476 -33.375465,-70.889697 -33.375179,-70.887742 -33.375191,-70.88526 -33.3755,-70.884222 -33.375817,-70.88151 -33.376078,-70.879603 -33.375852,-70.87797 -33.375402,-70.876523 -33.374448,-70.876032 -33.373746,-70.875659 -33.373575,-70.875129 -33.373538,-70.874391 -33.373594,-70.872619 -33.374729,-70.870891 -33.375464,-70.867725 -33.375645,-70.864448 -33.375605,-70.862918 -33.375717,-70.860135 -33.376557,-70.854187 -33.379106,-70.852703 -33.379886,-70.851798 -33.38066,-70.850999 -33.381088,-70.848256 -33.381755,-70.848016 -33.38152,-70.845319 -33.382594,-70.84296 -33.384013,-70.839818 -33.384884,-70.839195 -33.385288,-70.837935 -33.384934,-70.837558 -33.384585,-70.837433 -33.3837,-70.837581 -33.383166,-70.837414 -33.382769,-70.836983 -33.382377,-70.835066 -33.381696,-70.833369 -33.38141,-70.832836 -33.381197,-70.832566 -33.38089,-70.832913 -33.379821,-70.832893 -33.378846,-70.832237 -33.377792,-70.830368 -33.376889,-70.829508 -33.376192,-70.829197 -33.374326,-70.828636 -33.373462,-70.828442 -33.37274,-70.827746 -33.371789,-70.826787 -33.37117,-70.826319 -33.371054,-70.825443 -33.371104,-70.825138 -33.371006,-70.824819 -33.370667,-70.824524 -33.369982,-70.823984 -33.369504,-70.823516 -33.368463,-70.822761 -33.366454,-70.822701 -33.36618,-70.822851 -33.36573,-70.821869 -33.364378,-70.82125 -33.363129,-70.82077 -33.36269,-70.819752 -33.362614,-70.819129 -33.362777,-70.81814 -33.362314,-70.81769 -33.361921,-70.815715 -33.361498,-70.814365 -33.360344,-70.812664 -33.359998,-70.811214 -33.359339,-70.811126 -33.3577,-70.80975 -33.356948,-70.809193 -33.356001,-70.808144 -33.35515,-70.807615 -33.354478,-70.80719 -33.353496,-70.805741 -33.352868,-70.80447 -33.351959,-70.804132 -33.351624,-70.803641 -33.350476,-70.802189 -33.35126,-70.799649 -33.353041,-70.789777 -33.360476)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Quilicura', ST_GeomFromText('MULTIPOLYGON(((-70.695711 -33.382966,-70.695993 -33.382045,-70.697603 -33.382587,-70.701241 -33.383011,-70.702544 -33.383059,-70.704025 -33.383386,-70.705338 -33.383917,-70.706341 -33.385216,-70.70784 -33.386796,-70.708202 -33.387817,-70.708503 -33.388182,-70.709446 -33.388867,-70.711239 -33.391159,-70.714706 -33.390189,-70.716222 -33.390209,-70.717307 -33.390646,-70.719534 -33.391928,-70.721207 -33.392438,-70.723408 -33.392408,-70.724233 -33.392068,-70.725196 -33.391316,-70.725877 -33.391101,-70.727052 -33.391167,-70.727547 -33.391447,-70.727703 -33.391897,-70.727567 -33.392473,-70.727719 -33.392717,-70.728063 -33.392794,-70.728453 -33.392748,-70.728791 -33.392538,-70.729607 -33.391747,-70.730188 -33.391452,-70.731459 -33.391393,-70.732049 -33.391549,-70.733436 -33.392391,-70.735991 -33.392971,-70.736943 -33.393672,-70.738818 -33.391443,-70.740397 -33.389877,-70.742861 -33.389408,-70.748493 -33.389232,-70.749868 -33.388923,-70.750773 -33.388187,-70.751088 -33.386687,-70.751009 -33.385627,-70.751641 -33.385569,-70.754157 -33.384858,-70.75604 -33.384108,-70.758028 -33.382874,-70.763413 -33.378986,-70.768771 -33.376275,-70.77078 -33.37492,-70.774804 -33.37187,-70.779612 -33.3679,-70.784004 -33.364821,-70.799649 -33.353041,-70.802189 -33.35126,-70.803641 -33.350476,-70.801879 -33.347702,-70.799321 -33.345611,-70.798794 -33.344903,-70.797785 -33.34005,-70.797877 -33.338473,-70.793491 -33.341266,-70.766188 -33.335199,-70.732093 -33.327329,-70.730175 -33.327054,-70.727929 -33.326312,-70.72651 -33.326272,-70.718834 -33.324609,-70.718258 -33.325887,-70.708286 -33.322698,-70.708987 -33.321141,-70.709615 -33.320149,-70.710999 -33.319219,-70.711058 -33.319101,-70.710731 -33.31897,-70.708936 -33.318833,-70.707272 -33.31891,-70.704916 -33.319587,-70.69949 -33.320468,-70.698155 -33.32097,-70.696604 -33.322003,-70.695807 -33.322928,-70.695179 -33.323423,-70.694663 -33.323673,-70.693365 -33.323982,-70.692092 -33.324049,-70.690943 -33.32455,-70.690438 -33.325433,-70.690186 -33.327382,-70.689967 -33.328017,-70.689399 -33.328609,-70.688534 -33.328864,-70.687839 -33.328873,-70.687431 -33.328733,-70.686679 -33.328792,-70.68582 -33.329338,-70.685015 -33.329641,-70.684608 -33.329598,-70.684079 -33.329216,-70.683732 -33.329221,-70.683299 -33.329652,-70.682768 -33.329736,-70.682407 -33.330611,-70.682077 -33.330865,-70.681291 -33.331,-70.681548 -33.332058,-70.681052 -33.333253,-70.680876 -33.334166,-70.681148 -33.335752,-70.680088 -33.337733,-70.680406 -33.338379,-70.682225 -33.339578,-70.683205 -33.34009,-70.685248 -33.340679,-70.687205 -33.342283,-70.68758 -33.342904,-70.687846 -33.345558,-70.688553 -33.346906,-70.688691 -33.347491,-70.690346 -33.349171,-70.693358 -33.351608,-70.692801 -33.352915,-70.692176 -33.355631,-70.689438 -33.363803,-70.689206 -33.365575,-70.689283 -33.366237,-70.69257 -33.365903,-70.698602 -33.365888,-70.700316 -33.366169,-70.697887 -33.371984,-70.696931 -33.37377,-70.693552 -33.381344,-70.694689 -33.38169,-70.694052 -33.38342,-70.695477 -33.383779,-70.695711 -33.382966)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Quinta Normal', ST_GeomFromText('MULTIPOLYGON(((-70.705273 -33.407615,-70.704027 -33.407977,-70.7031 -33.40843,-70.700265 -33.410234,-70.698853 -33.410973,-70.697608 -33.411987,-70.69566 -33.41302,-70.694428 -33.413904,-70.693046 -33.415146,-70.692228 -33.416649,-70.691127 -33.41802,-70.68952 -33.419029,-70.687486 -33.420005,-70.684372 -33.421126,-70.683066 -33.421803,-70.677691 -33.423779,-70.67352 -33.42583,-70.671387 -33.426515,-70.671826 -33.428309,-70.671989 -33.428152,-70.672002 -33.428263,-70.675473 -33.427123,-70.677059 -33.426795,-70.678166 -33.426856,-70.679255 -33.427384,-70.680146 -33.428196,-70.680594 -33.42902,-70.680718 -33.429817,-70.680071 -33.438451,-70.681812 -33.438559,-70.681843 -33.437513,-70.681005 -33.437454,-70.68134 -33.436156,-70.683819 -33.436683,-70.683735 -33.437676,-70.684918 -33.437703,-70.684922 -33.437918,-70.685492 -33.438057,-70.685447 -33.438802,-70.691051 -33.439185,-70.691335 -33.439483,-70.691551 -33.439503,-70.691863 -33.444676,-70.692075 -33.445254,-70.692314 -33.447936,-70.698262 -33.447717,-70.70714 -33.448795,-70.707353 -33.442759,-70.70707 -33.438055,-70.710978 -33.438103,-70.721544 -33.436651,-70.72025 -33.430626,-70.718488 -33.424002,-70.716691 -33.416408,-70.71592 -33.415125,-70.716742 -33.414846,-70.719395 -33.413224,-70.722147 -33.412078,-70.72291 -33.41155,-70.721746 -33.410866,-70.72049 -33.410371,-70.716666 -33.409687,-70.712469 -33.407779,-70.710086 -33.40755,-70.705273 -33.407615)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Recoleta', ST_GeomFromText('MULTIPOLYGON(((-70.651606 -33.432151,-70.651721 -33.431166,-70.651044 -33.423356,-70.650113 -33.4177,-70.651779 -33.41745,-70.652911 -33.41747,-70.652816 -33.412937,-70.653482 -33.412932,-70.653575 -33.410497,-70.653558 -33.409303,-70.653203 -33.409307,-70.653146 -33.407366,-70.653287 -33.407344,-70.653106 -33.406479,-70.657211 -33.405254,-70.658289 -33.399704,-70.657748 -33.397655,-70.657155 -33.392072,-70.657328 -33.3917,-70.657404 -33.38884,-70.657131 -33.386311,-70.657463 -33.383167,-70.657733 -33.378398,-70.656825 -33.376536,-70.654859 -33.377156,-70.645263 -33.380764,-70.641379 -33.382695,-70.627894 -33.392585,-70.624091 -33.394712,-70.622323 -33.396023,-70.62162 -33.39673,-70.618043 -33.399165,-70.610561 -33.405017,-70.610962 -33.406479,-70.612112 -33.407997,-70.612617 -33.408374,-70.614375 -33.409082,-70.616765 -33.410271,-70.617906 -33.411336,-70.619101 -33.413027,-70.620204 -33.414267,-70.622401 -33.416259,-70.625308 -33.418416,-70.627114 -33.419438,-70.627657 -33.419605,-70.629405 -33.419756,-70.630324 -33.420022,-70.632347 -33.421599,-70.634379 -33.425787,-70.634728 -33.426689,-70.635049 -33.428322,-70.635521 -33.429082,-70.636145 -33.429596,-70.636015 -33.429796,-70.636243 -33.430767,-70.635364 -33.435924,-70.640599 -33.434803,-70.651606 -33.432151)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Renca', ST_GeomFromText('MULTIPOLYGON(((-70.696195 -33.382094,-70.695993 -33.382045,-70.695477 -33.383779,-70.694052 -33.38342,-70.694689 -33.38169,-70.693552 -33.381344,-70.689931 -33.389387,-70.687325 -33.394164,-70.682523 -33.401987,-70.680599 -33.405419,-70.678702 -33.417331,-70.678279 -33.418545,-70.67778 -33.419345,-70.677128 -33.420012,-70.674476 -33.422113,-70.671751 -33.42555,-70.671183 -33.425951,-70.671387 -33.426515,-70.67352 -33.42583,-70.677691 -33.423779,-70.683066 -33.421803,-70.684372 -33.421126,-70.687486 -33.420005,-70.68952 -33.419029,-70.691127 -33.41802,-70.692228 -33.416649,-70.693046 -33.415146,-70.694428 -33.413904,-70.69566 -33.41302,-70.697608 -33.411987,-70.698853 -33.410973,-70.700265 -33.410234,-70.7031 -33.40843,-70.704027 -33.407977,-70.705273 -33.407615,-70.710086 -33.40755,-70.712469 -33.407779,-70.717174 -33.409854,-70.719377 -33.410105,-70.721131 -33.410596,-70.72291 -33.41155,-70.722631 -33.411821,-70.723187 -33.412134,-70.727876 -33.413899,-70.728856 -33.413793,-70.730295 -33.413041,-70.731961 -33.412713,-70.736516 -33.412268,-70.740559 -33.412608,-70.743791 -33.41241,-70.748033 -33.412475,-70.752116 -33.41215,-70.755591 -33.412632,-70.759581 -33.412333,-70.762361 -33.412663,-70.76885 -33.414249,-70.770354 -33.414281,-70.77068 -33.414179,-70.771921 -33.414616,-70.772432 -33.414506,-70.77303 -33.414024,-70.773774 -33.413856,-70.775221 -33.413864,-70.776703 -33.413599,-70.777871 -33.413843,-70.782262 -33.413702,-70.782524 -33.406215,-70.782373 -33.405249,-70.764148 -33.389783,-70.756568 -33.38378,-70.75604 -33.384108,-70.754157 -33.384858,-70.751641 -33.385569,-70.751009 -33.385627,-70.751088 -33.386687,-70.750773 -33.388187,-70.749868 -33.388923,-70.748493 -33.389232,-70.742861 -33.389408,-70.740397 -33.389877,-70.738818 -33.391443,-70.736943 -33.393672,-70.735991 -33.392971,-70.733436 -33.392391,-70.732049 -33.391549,-70.731459 -33.391393,-70.730188 -33.391452,-70.729607 -33.391747,-70.728791 -33.392538,-70.728453 -33.392748,-70.728063 -33.392794,-70.727719 -33.392717,-70.727567 -33.392473,-70.727703 -33.391897,-70.727547 -33.391447,-70.727052 -33.391167,-70.725877 -33.391101,-70.725196 -33.391316,-70.724233 -33.392068,-70.723408 -33.392408,-70.722382 -33.392463,-70.721207 -33.392438,-70.719534 -33.391928,-70.717307 -33.390646,-70.716222 -33.390209,-70.714706 -33.390189,-70.711239 -33.391159,-70.709446 -33.388867,-70.708503 -33.388182,-70.708202 -33.387817,-70.70784 -33.386796,-70.706341 -33.385216,-70.705338 -33.383917,-70.7037 -33.383275,-70.702544 -33.383059,-70.701241 -33.383011,-70.697603 -33.382587,-70.696195 -33.382094)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('San Bernardo', ST_GeomFromText('MULTIPOLYGON(((-70.742094 -33.663208,-70.741779 -33.663237,-70.741208 -33.66235,-70.737887 -33.656426,-70.736293 -33.650443,-70.735742 -33.648134,-70.735494 -33.646406,-70.735606 -33.646446,-70.737016 -33.645723,-70.73799 -33.644928,-70.740493 -33.640939,-70.741117 -33.639137,-70.742749 -33.636953,-70.743067 -33.636351,-70.743109 -33.635707,-70.743743 -33.634456,-70.746287 -33.632489,-70.748107 -33.630073,-70.748364 -33.629196,-70.748742 -33.628868,-70.749942 -33.628438,-70.751683 -33.627539,-70.752549 -33.626883,-70.753644 -33.625305,-70.754594 -33.62336,-70.755883 -33.621917,-70.756912 -33.621166,-70.756962 -33.62089,-70.756791 -33.620616,-70.753539 -33.620111,-70.749066 -33.619071,-70.747065 -33.617949,-70.746727 -33.61754,-70.746968 -33.615882,-70.747921 -33.614075,-70.748384 -33.612505,-70.749186 -33.611391,-70.750214 -33.610595,-70.751286 -33.609292,-70.752064 -33.606982,-70.753085 -33.605864,-70.753715 -33.60443,-70.754358 -33.603593,-70.754386 -33.603169,-70.753779 -33.601771,-70.753332 -33.60129,-70.748759 -33.5984,-70.747472 -33.597748,-70.745895 -33.59716,-70.744933 -33.596412,-70.743485 -33.595001,-70.743182 -33.594272,-70.743832 -33.593851,-70.745338 -33.592135,-70.746065 -33.589989,-70.74731 -33.588424,-70.74904 -33.586926,-70.75017 -33.586211,-70.750839 -33.58447,-70.751353 -33.583763,-70.752714 -33.582565,-70.7531 -33.582044,-70.752783 -33.579433,-70.752865 -33.579138,-70.755332 -33.577077,-70.756447 -33.575661,-70.757702 -33.574612,-70.758354 -33.574235,-70.759232 -33.574112,-70.761717 -33.574076,-70.762786 -33.574687,-70.763489 -33.57464,-70.764954 -33.573109,-70.766041 -33.572468,-70.767418 -33.571961,-70.763377 -33.566433,-70.739322 -33.539428,-70.732826 -33.531864,-70.726398 -33.523915,-70.685379 -33.539112,-70.686039 -33.540371,-70.687611 -33.542144,-70.686241 -33.541171,-70.691948 -33.553601,-70.692918 -33.556131,-70.69546 -33.555898,-70.696664 -33.561103,-70.697019 -33.563154,-70.69705 -33.563722,-70.69682 -33.563819,-70.697094 -33.56483,-70.700798 -33.572966,-70.676675 -33.582439,-70.663241 -33.585164,-70.666814 -33.596524,-70.670615 -33.607477,-70.643157 -33.609909,-70.644347 -33.619621,-70.642214 -33.619832,-70.643142 -33.627223,-70.628692 -33.627794,-70.629773 -33.632316,-70.631234 -33.64284,-70.632246 -33.644165,-70.632764 -33.644525,-70.633388 -33.64467,-70.635364 -33.644797,-70.637238 -33.645322,-70.640579 -33.647096,-70.642489 -33.647621,-70.643809 -33.647848,-70.645614 -33.648558,-70.646898 -33.648846,-70.648078 -33.649381,-70.649433 -33.649546,-70.652394 -33.65053,-70.653053 -33.650583,-70.655019 -33.65022,-70.656333 -33.650111,-70.656991 -33.650133,-70.657616 -33.650338,-70.659317 -33.651324,-70.66015 -33.652872,-70.66024 -33.653901,-70.660798 -33.654238,-70.661728 -33.655082,-70.6628 -33.655709,-70.663424 -33.655853,-70.667536 -33.657769,-70.668856 -33.657966,-70.670071 -33.658408,-70.670445 -33.658861,-70.670963 -33.65919,-70.672805 -33.65993,-70.676804 -33.660701,-70.677984 -33.661235,-70.679303 -33.6614,-70.680644 -33.661764,-70.682031 -33.661653,-70.684689 -33.661128,-70.685347 -33.66115,-70.688191 -33.662639,-70.68944 -33.662958,-70.690756 -33.663002,-70.691381 -33.663146,-70.69403 -33.663125,-70.69596 -33.662762,-70.697348 -33.662713,-70.69801 -33.662887,-70.701374 -33.664797,-70.704089 -33.66534,-70.706068 -33.665588,-70.708713 -33.665353,-70.710033 -33.665518,-70.710855 -33.666423,-70.711241 -33.667488,-70.712691 -33.668721,-70.713282 -33.669018,-70.71419 -33.670534,-70.714442 -33.672211,-70.714433 -33.674489,-70.715133 -33.676618,-70.715265 -33.677747,-70.7161 -33.681159,-70.716402 -33.681644,-70.716929 -33.683302,-70.717838 -33.684879,-70.718248 -33.685301,-70.719877 -33.686318,-70.720808 -33.687161,-70.72111 -33.687645,-70.721655 -33.689288,-70.722012 -33.689788,-70.722685 -33.690512,-70.723274 -33.690687,-70.724347 -33.691344,-70.724794 -33.691766,-70.724988 -33.692314,-70.725918 -33.693126,-70.727618 -33.694019,-70.72894 -33.694276,-70.730293 -33.694287,-70.732795 -33.695077,-70.734833 -33.696424,-70.73603 -33.697752,-70.737315 -33.698009,-70.739285 -33.697798,-70.741959 -33.698005,-70.743871 -33.698528,-70.744497 -33.698733,-70.747471 -33.700265,-70.748758 -33.700614,-70.749867 -33.701179,-70.751185 -33.701282,-70.753205 -33.701712,-70.756678 -33.703435,-70.757998 -33.7036,-70.759349 -33.70352,-70.760686 -33.703638,-70.762458 -33.704469,-70.762869 -33.704891,-70.763982 -33.705639,-70.764572 -33.705875,-70.766482 -33.706306,-70.767663 -33.706839,-70.768147 -33.70723,-70.770178 -33.710884,-70.771145 -33.711665,-70.77229 -33.712229,-70.774405 -33.713665,-70.775083 -33.714664,-70.776535 -33.715897,-70.778445 -33.716297,-70.780289 -33.717035,-70.780773 -33.717455,-70.781077 -33.717971,-70.781633 -33.718329,-70.783133 -33.720142,-70.785895 -33.721951,-70.790985 -33.72747,-70.792168 -33.728095,-70.793046 -33.728984,-70.795163 -33.730512,-70.795682 -33.73084,-70.796307 -33.730984,-70.798353 -33.730863,-70.798979 -33.731098,-70.79957 -33.731365,-70.80061 -33.732114,-70.80147 -33.732987,-70.80265 -33.733459,-70.804583 -33.733186,-70.80587 -33.733473,-70.807698 -33.734287,-70.809221 -33.735395,-70.811388 -33.737564,-70.812117 -33.739173,-70.812482 -33.740849,-70.812326 -33.744779,-70.812154 -33.745301,-70.8123 -33.74698,-70.813548 -33.748918,-70.813742 -33.749465,-70.813699 -33.750031,-70.813966 -33.750546,-70.814378 -33.750968,-70.816326 -33.751429,-70.817742 -33.75263,-70.820178 -33.753603,-70.821078 -33.75425,-70.824754 -33.751575,-70.825349 -33.750535,-70.826079 -33.748572,-70.825937 -33.745996,-70.824982 -33.741517,-70.824576 -33.741081,-70.823728 -33.740578,-70.821682 -33.739761,-70.821044 -33.738776,-70.820522 -33.736979,-70.820588 -33.735947,-70.820973 -33.735389,-70.821264 -33.733506,-70.821072 -33.730673,-70.821324 -33.726986,-70.821653 -33.725876,-70.822851 -33.724164,-70.823552 -33.72187,-70.823809 -33.721498,-70.824388 -33.721047,-70.823649 -33.720437,-70.822625 -33.720213,-70.820291 -33.719747,-70.818435 -33.719823,-70.816923 -33.720452,-70.814712 -33.721585,-70.813468 -33.722448,-70.81278 -33.722717,-70.811895 -33.722836,-70.809843 -33.722203,-70.807453 -33.720698,-70.80636 -33.720247,-70.806836 -33.718668,-70.806747 -33.718138,-70.805833 -33.716012,-70.805703 -33.715075,-70.805256 -33.714533,-70.804692 -33.714162,-70.804597 -33.712731,-70.804301 -33.711712,-70.803325 -33.710526,-70.801593 -33.709507,-70.798995 -33.7074,-70.797705 -33.704379,-70.796758 -33.70377,-70.795687 -33.70335,-70.794607 -33.701917,-70.794621 -33.701629,-70.794262 -33.700752,-70.792501 -33.699156,-70.791839 -33.698124,-70.791567 -33.697106,-70.791446 -33.696048,-70.792776 -33.694696,-70.793034 -33.694129,-70.793498 -33.692852,-70.793609 -33.691887,-70.793854 -33.691467,-70.793854 -33.690269,-70.794441 -33.688847,-70.79493 -33.688238,-70.796132 -33.687657,-70.796326 -33.686686,-70.795665 -33.684952,-70.79553 -33.684177,-70.79562 -33.683513,-70.796158 -33.683099,-70.796532 -33.68249,-70.797317 -33.681702,-70.798298 -33.681113,-70.799129 -33.680286,-70.799121 -33.679258,-70.799452 -33.677977,-70.80124 -33.674947,-70.801533 -33.673962,-70.801523 -33.673344,-70.801967 -33.672643,-70.803548 -33.672147,-70.803531 -33.670809,-70.803298 -33.669706,-70.802488 -33.668715,-70.802465 -33.668412,-70.800092 -33.66857,-70.798754 -33.668281,-70.798447 -33.667491,-70.798346 -33.666186,-70.797842 -33.665313,-70.795228 -33.663868,-70.793686 -33.662225,-70.792533 -33.660163,-70.790073 -33.658503,-70.78879 -33.657909,-70.787281 -33.656934,-70.786497 -33.656205,-70.785997 -33.655521,-70.785252 -33.655158,-70.784517 -33.6542,-70.784055 -33.653342,-70.782956 -33.653183,-70.760055 -33.661727,-70.757197 -33.662909,-70.754206 -33.662851,-70.753024 -33.662966,-70.751776 -33.663307,-70.750283 -33.66414,-70.749157 -33.664426,-70.746024 -33.664065,-70.74353 -33.663334,-70.742094 -33.663208)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('San Joaquín', ST_GeomFromText('MULTIPOLYGON(((-70.623416 -33.47338,-70.620297 -33.485375,-70.619896 -33.486086,-70.618488 -33.487526,-70.614039 -33.507798,-70.613551 -33.508474,-70.611563 -33.510388,-70.611266 -33.513059,-70.615016 -33.513108,-70.619926 -33.514328,-70.627252 -33.517704,-70.636587 -33.518728,-70.637223 -33.513136,-70.638607 -33.507301,-70.639559 -33.497284,-70.641715 -33.480918,-70.641947 -33.476882,-70.640615 -33.476725,-70.63743 -33.475849,-70.634628 -33.47466,-70.627907 -33.472358,-70.625523 -33.470859,-70.624579 -33.469957,-70.624218 -33.470453,-70.623416 -33.47338)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('San Miguel', ST_GeomFromText('MULTIPOLYGON(((-70.636595 -33.518729,-70.637405 -33.518786,-70.638107 -33.518681,-70.658071 -33.514705,-70.671235 -33.510698,-70.668648 -33.505235,-70.666086 -33.50044,-70.663424 -33.494482,-70.661748 -33.490279,-70.655067 -33.476725,-70.65388 -33.476877,-70.650986 -33.476948,-70.641947 -33.476882,-70.641715 -33.480918,-70.639559 -33.497284,-70.638607 -33.507301,-70.637223 -33.513136,-70.636595 -33.518729)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('San Ramón', ST_GeomFromText('MULTIPOLYGON(((-70.638107 -33.518681,-70.637405 -33.518786,-70.636595 -33.518729,-70.635462 -33.529148,-70.635079 -33.530532,-70.63476 -33.532888,-70.634102 -33.542666,-70.632926 -33.549346,-70.63102 -33.558066,-70.632464 -33.558143,-70.654708 -33.555,-70.653546 -33.55002,-70.650988 -33.540844,-70.650916 -33.540186,-70.651108 -33.539787,-70.648003 -33.528614,-70.647708 -33.528235,-70.644621 -33.517367,-70.638107 -33.518681)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Santiago', ST_GeomFromText('MULTIPOLYGON(((-70.651752 -33.432116,-70.640599 -33.434803,-70.635364 -33.435924,-70.635288 -33.436885,-70.634578 -33.439573,-70.629842 -33.455426,-70.626053 -33.468832,-70.625762 -33.469206,-70.624579 -33.469957,-70.625523 -33.470859,-70.627907 -33.472358,-70.634628 -33.47466,-70.63743 -33.475849,-70.640615 -33.476725,-70.642889 -33.476957,-70.652433 -33.476929,-70.65388 -33.476877,-70.657236 -33.476438,-70.661063 -33.476125,-70.669514 -33.476175,-70.671728 -33.476387,-70.671682 -33.47847,-70.680932 -33.478464,-70.680755 -33.476479,-70.676261 -33.476669,-70.673609 -33.476447,-70.672017 -33.476533,-70.671983 -33.475829,-70.672612 -33.475463,-70.672777 -33.475177,-70.672939 -33.470634,-70.680074 -33.470715,-70.679692 -33.470081,-70.679048 -33.469437,-70.677831 -33.450944,-70.677933 -33.450492,-70.679016 -33.45073,-70.679089 -33.448368,-70.679454 -33.446017,-70.679563 -33.443934,-70.691848 -33.44449,-70.691551 -33.439503,-70.691335 -33.439483,-70.691051 -33.439185,-70.685447 -33.438802,-70.685492 -33.438057,-70.684922 -33.437918,-70.684918 -33.437703,-70.683735 -33.437676,-70.683819 -33.436683,-70.68134 -33.436156,-70.681005 -33.437454,-70.681843 -33.437513,-70.681812 -33.438559,-70.680071 -33.438451,-70.680582 -33.432763,-70.680718 -33.429817,-70.680594 -33.42902,-70.679876 -33.427911,-70.679255 -33.427384,-70.678166 -33.426856,-70.676657 -33.426828,-70.672002 -33.428263,-70.671989 -33.428152,-70.671826 -33.428309,-70.671387 -33.426515,-70.667998 -33.427761,-70.661277 -33.429937,-70.651752 -33.432116)))', 4326));
INSERT INTO comuna (nombre, geom) VALUES ('Vitacura', ST_GeomFromText('MULTIPOLYGON(((-70.579445 -33.35201,-70.577164 -33.352179,-70.576134 -33.35261,-70.575395 -33.353072,-70.573405 -33.355502,-70.57287 -33.355787,-70.572126 -33.355971,-70.571545 -33.355978,-70.570253 -33.355716,-70.567592 -33.355471,-70.566106 -33.355977,-70.564801 -33.357248,-70.564143 -33.357604,-70.560257 -33.358524,-70.557421 -33.358882,-70.554841 -33.358871,-70.552772 -33.359201,-70.550335 -33.359275,-70.548904 -33.360469,-70.548666 -33.36169,-70.547719 -33.363879,-70.546905 -33.364803,-70.544846 -33.366118,-70.541184 -33.370069,-70.540618 -33.370267,-70.539584 -33.370524,-70.534227 -33.370451,-70.530326 -33.370603,-70.527538 -33.370187,-70.524864 -33.369496,-70.523664 -33.36945,-70.522401 -33.369908,-70.519471 -33.370365,-70.518496 -33.371378,-70.517573 -33.372764,-70.522411 -33.374961,-70.524944 -33.375874,-70.525325 -33.376206,-70.527093 -33.377147,-70.528749 -33.378649,-70.529351 -33.379517,-70.532352 -33.382168,-70.533885 -33.383816,-70.534943 -33.384142,-70.53734 -33.385364,-70.543429 -33.388143,-70.547235 -33.389508,-70.548278 -33.390077,-70.552537 -33.391773,-70.561611 -33.394956,-70.571944 -33.398144,-70.586645 -33.404169,-70.59415 -33.406339,-70.599163 -33.408247,-70.602263 -33.408404,-70.605494 -33.409283,-70.614542 -33.409166,-70.612617 -33.408374,-70.612112 -33.407997,-70.610962 -33.406479,-70.610561 -33.405021,-70.610486 -33.40321,-70.610071 -33.400986,-70.609291 -33.399184,-70.608542 -33.39686,-70.60743 -33.395167,-70.605857 -33.393166,-70.602265 -33.389833,-70.601713 -33.389144,-70.601451 -33.388485,-70.601521 -33.387753,-70.602001 -33.386736,-70.602818 -33.385994,-70.603262 -33.385326,-70.603658 -33.384276,-70.603883 -33.382949,-70.603619 -33.382116,-70.602896 -33.381185,-70.601002 -33.379816,-70.600156 -33.37899,-70.60002 -33.378365,-70.600089 -33.375333,-70.599822 -33.374326,-70.599088 -33.372803,-70.597778 -33.371565,-70.597605 -33.371219,-70.59734 -33.365787,-70.597746 -33.365294,-70.601062 -33.362708,-70.597367 -33.360456,-70.596383 -33.358866,-70.595038 -33.357978,-70.592628 -33.355535,-70.592041 -33.355229,-70.589788 -33.354631,-70.587252 -33.354454,-70.586833 -33.354251,-70.585607 -33.353012,-70.583811 -33.352408,-70.582754 -33.351376,-70.582515 -33.350966,-70.581343 -33.351359,-70.58015 -33.351967,-70.579445 -33.35201)))', 4326));

-- 07-lab2.sql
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

COMMIT;
