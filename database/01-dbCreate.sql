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

