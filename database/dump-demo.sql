--
-- PostgreSQL database dump
--

-- Dumped from database version 16.4 (Debian 16.4-1.pgdg120+2)
-- Dumped by pg_dump version 16.4 (Debian 16.4-1.pgdg120+2)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: tiger; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA tiger;


--
-- Name: tiger_data; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA tiger_data;


--
-- Name: topology; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA topology;


--
-- Name: SCHEMA topology; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA topology IS 'PostGIS Topology schema';


--
-- Name: fuzzystrmatch; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS fuzzystrmatch WITH SCHEMA public;


--
-- Name: EXTENSION fuzzystrmatch; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION fuzzystrmatch IS 'determine similarities and distance between strings';


--
-- Name: postgis; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA public;


--
-- Name: EXTENSION postgis; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION postgis IS 'PostGIS geometry and geography spatial types and functions';


--
-- Name: postgis_tiger_geocoder; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS postgis_tiger_geocoder WITH SCHEMA tiger;


--
-- Name: EXTENSION postgis_tiger_geocoder; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION postgis_tiger_geocoder IS 'PostGIS tiger geocoder and reverse geocoder';


--
-- Name: postgis_topology; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS postgis_topology WITH SCHEMA topology;


--
-- Name: EXTENSION postgis_topology; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION postgis_topology IS 'PostGIS topology spatial types and functions';


--
-- Name: agregar_paquete_ruta(integer, integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.agregar_paquete_ruta(IN p_ruta integer, IN p_paquete integer)
    LANGUAGE plpgsql
    AS $$
BEGIN
 PERFORM 1 FROM paquete WHERE id=p_paquete FOR UPDATE;
 PERFORM 1 FROM ruta WHERE id=p_ruta FOR UPDATE;
 INSERT INTO ruta_paquete(ruta_id,paquete_id) VALUES(p_ruta,p_paquete);
 UPDATE paquete SET estado='En reparto',despachado_at=coalesce(despachado_at,now()),fecha_reprogramada=NULL WHERE id=p_paquete;
 INSERT INTO evento_seguimiento(paquete_id,estado,descripcion) VALUES(p_paquete,'En reparto','Asignado a ruta '||p_ruta);
END $$;


--
-- Name: asignar_ruta(integer, integer, integer, timestamp without time zone, integer[], integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.asignar_ruta(IN p_centro_id integer, IN p_repartidor_id integer, IN p_vehiculo_id integer, IN p_fecha timestamp without time zone, IN p_paquetes integer[], INOUT p_ruta_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql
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
$$;


--
-- Name: audit_destination_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.audit_destination_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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
$$;


--
-- Name: check_route_capacity(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_route_capacity() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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
$$;


--
-- Name: completar_destino_devolucion(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.completar_destino_devolucion() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.paquete_origen_id IS NOT NULL AND NEW.ubicacion_destino IS NULL THEN
        SELECT ubicacion INTO NEW.ubicacion_destino FROM centro_distribucion WHERE id = NEW.centro_id;
    END IF;
    RETURN NEW;
END $$;


--
-- Name: crear_envio(integer, numeric, numeric, character varying, public.geometry, timestamp without time zone, integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.crear_envio(IN p_cliente_id integer, IN p_peso numeric, IN p_volumen numeric, IN p_direccion character varying, IN p_destino public.geometry, IN p_fecha_compromiso timestamp without time zone, INOUT p_paquete_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: planificar_rutas(integer, integer[], integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.planificar_rutas(IN p_centro_id integer, INOUT p_rutas integer[], INOUT p_sin_asignar integer)
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: proteger_asignacion(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.proteger_asignacion() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: proteger_auditoria(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.proteger_auditoria() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    RAISE EXCEPTION 'La auditoría de direcciones es inmutable' USING ERRCODE='23514';
END $$;


--
-- Name: proteger_destino_final(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.proteger_destino_final() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF OLD.estado IN ('Entregado', 'Devuelto a origen')
       AND NEW.ubicacion_destino IS DISTINCT FROM OLD.ubicacion_destino THEN
        RAISE EXCEPTION 'No se puede cambiar el destino de un paquete en estado final' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;


--
-- Name: proteger_paquete(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.proteger_paquete() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: proteger_ruta(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.proteger_ruta() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: proteger_vehiculo(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.proteger_vehiculo() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: quitar_paquete_ruta(integer, integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.quitar_paquete_ruta(IN p_ruta integer, IN p_paquete integer)
    LANGUAGE plpgsql
    AS $$
BEGIN
 PERFORM 1 FROM paquete WHERE id=p_paquete FOR UPDATE;
 PERFORM 1 FROM ruta WHERE id=p_ruta FOR UPDATE;
 DELETE FROM ruta_paquete WHERE ruta_id=p_ruta AND paquete_id=p_paquete;
 IF NOT FOUND THEN RAISE EXCEPTION 'Asignación inexistente' USING ERRCODE='P0002'; END IF;
 UPDATE paquete SET estado='En centro' WHERE id=p_paquete;
 INSERT INTO evento_seguimiento(paquete_id,estado,descripcion) VALUES(p_paquete,'En centro','Retirado de ruta '||p_ruta);
END $$;


--
-- Name: refrescar_mv_rendimiento(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.refrescar_mv_rendimiento() RETURNS void
    LANGUAGE plpgsql
    AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY mv_rendimiento_entregas;
END $$;


--
-- Name: registrar_entrega_exitosa(integer, integer, public.geometry); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.registrar_entrega_exitosa(IN p_paquete_id integer, IN p_ruta_id integer, IN p_ubicacion public.geometry)
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: registrar_entrega_fallida(integer, integer, character varying); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.registrar_entrega_fallida(IN p_paquete_id integer, IN p_ruta_id integer, IN p_motivo character varying DEFAULT NULL::character varying)
    LANGUAGE plpgsql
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
$$;


--
-- Name: validar_entrega_gps(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.validar_entrega_gps() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: validar_perfiles(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.validar_perfiles() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: auditoria_direccion; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.auditoria_direccion (
    id integer NOT NULL,
    paquete_id integer NOT NULL,
    direccion_anterior character varying(255) NOT NULL,
    direccion_nueva character varying(255) NOT NULL,
    usuario_id integer,
    fecha timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- Name: auditoria_direccion_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.auditoria_direccion_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: auditoria_direccion_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.auditoria_direccion_id_seq OWNED BY public.auditoria_direccion.id;


--
-- Name: centro_distribucion; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.centro_distribucion (
    id integer NOT NULL,
    nombre character varying(64) NOT NULL,
    direccion character varying(128) NOT NULL,
    ciudad character varying(64) NOT NULL,
    ubicacion public.geometry(Point,4326),
    cobertura public.geometry(MultiPolygon,4326)
);


--
-- Name: centro_distribucion_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.centro_distribucion_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: centro_distribucion_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.centro_distribucion_id_seq OWNED BY public.centro_distribucion.id;


--
-- Name: comuna; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.comuna (
    id integer NOT NULL,
    nombre character varying(64) NOT NULL,
    geom public.geometry(MultiPolygon,4326) NOT NULL
);


--
-- Name: comuna_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.comuna_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: comuna_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.comuna_id_seq OWNED BY public.comuna.id;


--
-- Name: evento_seguimiento; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.evento_seguimiento (
    id integer NOT NULL,
    paquete_id integer NOT NULL,
    estado character varying(32) NOT NULL,
    descripcion character varying(255) NOT NULL,
    fecha timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- Name: evento_seguimiento_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.evento_seguimiento_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: evento_seguimiento_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.evento_seguimiento_id_seq OWNED BY public.evento_seguimiento.id;


--
-- Name: paquete; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.paquete (
    id integer NOT NULL,
    codigo character varying(64) DEFAULT ('G5-'::text || replace((gen_random_uuid())::text, '-'::text, ''::text)) NOT NULL,
    estado character varying(32) DEFAULT 'Registrado'::character varying NOT NULL,
    peso numeric(10,2) NOT NULL,
    volumen numeric(10,2) NOT NULL,
    direccion_destino character varying(255) NOT NULL,
    intentos integer DEFAULT 0 NOT NULL,
    fecha_compromiso timestamp without time zone NOT NULL,
    fecha_reprogramada timestamp without time zone,
    despachado_at timestamp without time zone,
    entregado_at timestamp without time zone,
    cliente_id integer NOT NULL,
    centro_id integer NOT NULL,
    ubicacion_destino public.geometry(Point,4326),
    ubicacion_entrega public.geometry(Point,4326),
    paquete_origen_id integer,
    CONSTRAINT ck_paquete_intentos CHECK ((intentos >= 0)),
    CONSTRAINT ck_paquete_no_auto_origen CHECK ((paquete_origen_id IS DISTINCT FROM id)),
    CONSTRAINT ck_paquete_peso CHECK ((peso > (0)::numeric)),
    CONSTRAINT ck_paquete_volumen CHECK ((volumen > (0)::numeric)),
    CONSTRAINT paquete_estado_check CHECK (((estado)::text = ANY ((ARRAY['Registrado'::character varying, 'En centro'::character varying, 'En reparto'::character varying, 'Entregado'::character varying, 'Reprogramado'::character varying, 'Devuelto a origen'::character varying])::text[])))
);


--
-- Name: ruta_paquete; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ruta_paquete (
    ruta_id integer NOT NULL,
    paquete_id integer NOT NULL,
    resultado character varying(32) DEFAULT 'Pendiente'::character varying NOT NULL,
    fecha_resultado timestamp without time zone,
    orden integer,
    CONSTRAINT ck_ruta_paquete_resultado_fecha CHECK (((((resultado)::text = 'Pendiente'::text) AND (fecha_resultado IS NULL)) OR (((resultado)::text <> 'Pendiente'::text) AND (fecha_resultado IS NOT NULL)))),
    CONSTRAINT ruta_paquete_resultado_check CHECK (((resultado)::text = ANY ((ARRAY['Pendiente'::character varying, 'Entregado'::character varying, 'Fallido'::character varying])::text[])))
);


--
-- Name: mv_entregas_fallidas_comuna; Type: MATERIALIZED VIEW; Schema: public; Owner: -
--

CREATE MATERIALIZED VIEW public.mv_entregas_fallidas_comuna AS
 SELECT c.id AS comuna_id,
    c.nombre,
    (count(*) FILTER (WHERE ((rp.resultado)::text = 'Fallido'::text)))::integer AS fallidas,
    (count(rp.paquete_id))::integer AS intentos,
    COALESCE(round(((100.0 * (count(*) FILTER (WHERE ((rp.resultado)::text = 'Fallido'::text)))::numeric) / (NULLIF(count(rp.paquete_id), 0))::numeric), 1), (0)::numeric) AS tasa_fallo,
    c.geom
   FROM (public.comuna c
     LEFT JOIN (public.paquete p
     JOIN public.ruta_paquete rp ON (((rp.paquete_id = p.id) AND ((rp.resultado)::text <> 'Pendiente'::text)))) ON (public.st_contains(c.geom, p.ubicacion_destino)))
  GROUP BY c.id, c.nombre, c.geom
  WITH NO DATA;


--
-- Name: repartidor; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.repartidor (
    id integer NOT NULL,
    usuario_id integer NOT NULL,
    centro_id integer NOT NULL
);


--
-- Name: ruta; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ruta (
    id integer NOT NULL,
    centro_id integer NOT NULL,
    repartidor_id integer NOT NULL,
    vehiculo_id integer NOT NULL,
    fecha timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    trazado public.geometry(LineString,4326)
);


--
-- Name: usuario; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usuario (
    id integer NOT NULL,
    nombre character varying(64) NOT NULL,
    email character varying(128) NOT NULL,
    rol character varying(16) NOT NULL,
    keycloak_id character varying(128) NOT NULL,
    CONSTRAINT usuario_rol_check CHECK (((rol)::text = ANY ((ARRAY['cliente'::character varying, 'repartidor'::character varying, 'despachador'::character varying])::text[])))
);


--
-- Name: mv_rendimiento_entregas; Type: MATERIALIZED VIEW; Schema: public; Owner: -
--

CREATE MATERIALIZED VIEW public.mv_rendimiento_entregas AS
 SELECT r.centro_id,
    c.nombre AS centro_nombre,
    r.repartidor_id,
    u.nombre AS repartidor_nombre,
    (count(*) FILTER (WHERE ((rp.resultado)::text = 'Entregado'::text)))::integer AS entregas_totales,
    (count(*) FILTER (WHERE (((rp.resultado)::text = 'Entregado'::text) AND (rp.fecha_resultado <= p.fecha_compromiso))))::integer AS entregas_a_tiempo,
    (count(*))::integer AS intentos_totales,
    (count(DISTINCT p.id))::integer AS paquetes_atendidos,
    array_agg(DISTINCT p.id) AS paquete_ids,
    round(((100.0 * (count(*) FILTER (WHERE (((rp.resultado)::text = 'Entregado'::text) AND (rp.fecha_resultado <= p.fecha_compromiso))))::numeric) / (NULLIF(count(*) FILTER (WHERE ((rp.resultado)::text = 'Entregado'::text)), 0))::numeric), 2) AS pct_a_tiempo,
    round(((count(*))::numeric / (NULLIF(count(DISTINCT p.id), 0))::numeric), 2) AS intentos_promedio
   FROM (((((public.ruta_paquete rp
     JOIN public.ruta r ON ((r.id = rp.ruta_id)))
     JOIN public.paquete p ON ((p.id = rp.paquete_id)))
     JOIN public.centro_distribucion c ON ((c.id = r.centro_id)))
     JOIN public.repartidor rep ON ((rep.id = r.repartidor_id)))
     JOIN public.usuario u ON ((u.id = rep.usuario_id)))
  WHERE ((rp.resultado)::text = ANY ((ARRAY['Entregado'::character varying, 'Fallido'::character varying])::text[]))
  GROUP BY r.centro_id, c.nombre, r.repartidor_id, u.nombre
  WITH NO DATA;


--
-- Name: paquete_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.paquete_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: paquete_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.paquete_id_seq OWNED BY public.paquete.id;


--
-- Name: posicion_vehiculo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.posicion_vehiculo (
    id bigint NOT NULL,
    vehiculo_id integer NOT NULL,
    ubicacion public.geometry(Point,4326) NOT NULL,
    registrada_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: posicion_vehiculo_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.posicion_vehiculo_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: posicion_vehiculo_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.posicion_vehiculo_id_seq OWNED BY public.posicion_vehiculo.id;


--
-- Name: repartidor_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.repartidor_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: repartidor_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.repartidor_id_seq OWNED BY public.repartidor.id;


--
-- Name: ruta_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.ruta_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ruta_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.ruta_id_seq OWNED BY public.ruta.id;


--
-- Name: usuario_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.usuario_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: usuario_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.usuario_id_seq OWNED BY public.usuario.id;


--
-- Name: vehiculo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.vehiculo (
    id integer NOT NULL,
    patente character varying(16) NOT NULL,
    capacidad_peso numeric(10,2) NOT NULL,
    capacidad_volumen numeric(10,2) NOT NULL,
    centro_id integer NOT NULL,
    CONSTRAINT ck_vehiculo_capacidad_peso CHECK ((capacidad_peso > (0)::numeric)),
    CONSTRAINT ck_vehiculo_capacidad_volumen CHECK ((capacidad_volumen > (0)::numeric))
);


--
-- Name: vehiculo_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.vehiculo_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: vehiculo_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.vehiculo_id_seq OWNED BY public.vehiculo.id;


--
-- Name: auditoria_direccion id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auditoria_direccion ALTER COLUMN id SET DEFAULT nextval('public.auditoria_direccion_id_seq'::regclass);


--
-- Name: centro_distribucion id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.centro_distribucion ALTER COLUMN id SET DEFAULT nextval('public.centro_distribucion_id_seq'::regclass);


--
-- Name: comuna id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comuna ALTER COLUMN id SET DEFAULT nextval('public.comuna_id_seq'::regclass);


--
-- Name: evento_seguimiento id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.evento_seguimiento ALTER COLUMN id SET DEFAULT nextval('public.evento_seguimiento_id_seq'::regclass);


--
-- Name: paquete id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paquete ALTER COLUMN id SET DEFAULT nextval('public.paquete_id_seq'::regclass);


--
-- Name: posicion_vehiculo id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.posicion_vehiculo ALTER COLUMN id SET DEFAULT nextval('public.posicion_vehiculo_id_seq'::regclass);


--
-- Name: repartidor id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.repartidor ALTER COLUMN id SET DEFAULT nextval('public.repartidor_id_seq'::regclass);


--
-- Name: ruta id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ruta ALTER COLUMN id SET DEFAULT nextval('public.ruta_id_seq'::regclass);


--
-- Name: usuario id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario ALTER COLUMN id SET DEFAULT nextval('public.usuario_id_seq'::regclass);


--
-- Name: vehiculo id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.vehiculo ALTER COLUMN id SET DEFAULT nextval('public.vehiculo_id_seq'::regclass);


--
-- Data for Name: auditoria_direccion; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.auditoria_direccion (id, paquete_id, direccion_anterior, direccion_nueva, usuario_id, fecha) FROM stdin;
\.


--
-- Data for Name: centro_distribucion; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.centro_distribucion (id, nombre, direccion, ciudad, ubicacion, cobertura) FROM stdin;
1	CD Santiago G5	Alameda 1000	Santiago	0101000020E61000009A99999999A951C0295C8FC2F5B840C0	0106000020E6100000010000000103000000010000000B000000CDCCCCCCCCAC51C0B81E85EB51B840C05C8FC2F528AC51C0A4703D0AD7B340C09A99999999A951C0C3F5285C8FB240C0D7A3703D0AA751C03333333333B340C085EB51B81EA551C06666666666B640C0CDCCCCCCCCA451C0EC51B81E85BB40C0AE47E17A14A651C08FC2F5285CBF40C0295C8FC2F5A851C0713D0AD7A3C040C0EC51B81E85AB51C08FC2F5285CBF40C0CDCCCCCCCCAC51C05C8FC2F528BC40C0CDCCCCCCCCAC51C0B81E85EB51B840C0
3	CD Maipu G5	Av. Pajaritos 3000	Maipu	0101000020E61000008D976E1283B051C0C520B07268C140C0	0106000020E6100000010000000103000000010000000900000085EB51B81EB551C00000000000C040C03333333333B351C07B14AE47E1BA40C0713D0AD7A3B051C09A99999999B940C0AE47E17A14AE51C0EC51B81E85BB40C085EB51B81EAD51C00000000000C040C0F6285C8FC2AD51C0F6285C8FC2C540C0713D0AD7A3B051C09A99999999C940C0A4703D0AD7B351C048E17A14AEC740C085EB51B81EB551C00000000000C040C0
2	CD Valparaiso G5	Errazuriz 700	Valparaiso	0101000020E6100000C74B378941E851C085EB51B81E8540C0	0106000020E610000001000000010300000001000000070000000AD7A3703DEA51C085EB51B81E8540C0295C8FC2F5E851C0B81E85EB518840C06666666666E651C0295C8FC2F58840C085EB51B81EE551C085EB51B81E8540C06666666666E651C052B81E85EB8140C0295C8FC2F5E851C052B81E85EB8140C00AD7A3703DEA51C085EB51B81E8540C0
\.


--
-- Data for Name: comuna; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.comuna (id, nombre, geom) FROM stdin;
1	Calera de Tango	0106000020E610000001000000010300000001000000A8000000C576F700DDB051C09A7CB3CD8DC940C030F65E7CD1B051C0DA37F7578FC940C0AAF3A8F8BFB051C091B586527BC940C0E884D04197B051C0DE1E84807CC940C09C3237DF88B051C0FA9B508880C940C0488787307EB051C0D0F1D1E28CC940C0118AADA069B051C0944A7842AFC940C0D367075C57B051C00C23BDA8DDC940C063B7CF2A33B051C01E53776517CA40C0067FBF982DB051C0919C4CDC2ACA40C087A757CA32B051C0A16AF46A80CA40C0724F57772CB051C0AA656B7D91CA40C018B0E42A16B051C0B3CEF8BEB8CA40C0ED6305BF0DB051C01FBFB7E9CFCA40C02E1C08C902B051C019C748F608CB40C055D97745F0AF51C00796236420CB40C0527E52EDD3AF51C03C17467A51CB40C056B60F79CBAF51C03DB9A64066CB40C02DEC6987BFAF51C0F8FF71C284CB40C0D49D279EB3AF51C092E86514CBCB40C0F86D88F19AAF51C034D93F4F03CC40C0753E3C4B90AF51C0D976DA1A11CC40C043041C4295AF51C02D0B26FE28CC40C0842D76FBACAF51C09278793A57CC40C0FFCF61BEBCAF51C05C3D27BD6FCC40C03FABCC94D6AF51C0ED9FA70183CC40C07C65DEAAEBAF51C094F6065F98CC40C0F0C16B9736B051C0B7B41A12F7CC40C0575A46EA3DB051C0325706D506CD40C0DBA337DC47B051C0037B4CA434CD40C076DEC66647B051C0198C118942CD40C04CE0D6DD3CB051C0535C55F65DCD40C0EC866D8B32B051C070E998F38CCD40C0EF1F0BD121B051C05EA10F96B1CD40C054FCDF1115B051C073DBBE47FDCD40C016C0948103B051C0F20C1AFA27CE40C0BF27D6A9F2AF51C0CC086F0F42CE40C061360186E5AF51C078D1579066CE40C077BF0AF0DDAF51C0462575029ACE40C025CADE52CEAF51C0F818AC38D5CE40C093020B60CAAF51C065FCFB8C0BCF40C01FBFB7E9CFAF51C047CCECF318CF40C0EA2285B2F0AF51C07573F1B73DCF40C0AD50A4FB39B051C0E77118CC5FCF40C00FBA84436FB051C0EAAF575870CF40C02594BE1072B051C0EC34D25279CF40C0CC7C073F71B051C08EB1135E82CF40C08D26176360B051C0C9E9EBF99ACF40C080F0A1444BB051C039D1AE42CACF40C0E7340BB43BB051C03C8386FE09D040C0CDE847C329B051C08DB5BFB33DD040C0637D03931BB051C076FBAC3253D040C066F9BA0CFFAF51C026C808A870D040C010C99063EBAF51C01EC022BF7ED040C03D601E32E5AF51C01363997E89D040C028BA2EFCE0AF51C0DB8B683BA6D040C0849B8C2AC3AF51C0350A4966F5D040C040683D7C99AF51C02060ADDA35D140C040170D198FAF51C04C6BD3D85ED140C028EFE3688EAF51C071E316F373D140C0C0081A3389AF51C0670B08AD87D140C09E60FF756EAF51C0EF54C03DCFD140C0AF7AC03C64AF51C090DD054A0AD240C09AB1683A3BAF51C029232E008DD240C03D2828452BAF51C033A31F0DA7D240C0732F302B14AF51C0A45016BEBED240C0DF196D5512AF51C016F88A6EBDD240C0CB129D6516AF51C07CB60E0EF6D240C05B5EB9DE36AF51C046274BADF7D340C00377A04E79AF51C0A33F34F3E4D440C01366DAFE95AF51C09529E620E8D440C0FE8172DBBEAF51C089B5F81400D540C072A43330F2AF51C0594E42E90BD540C0AAEFFCA204B051C094FB1D8A02D540C0BC7A15191DB051C09C1A683EE7D440C09946938B31B051C0122EE411DCD440C09B1C3EE944B051C07A8F334DD8D440C047E867EA75B051C0AE9CBD33DAD440C0520ABABDA4B051C0AAF06778B3D440C03F8D7BF31BB251C0CEA623809BD340C0FAD005F52DB251C0378DEDB5A0D340C0FC89CA8635B251C088855AD3BCD340C097C79A9141B251C03CDBA337DCD340C043705CC64DB251C0AD6BB41CE8D340C0BC5983F755B251C0603C8386FED340C0C7F0D8CF62B251C0B3D0CE6916D440C05C5A0D897BB251C03D5FB35C36D440C0F81C588E90B251C0B1A888D349D440C00D0055DCB8B251C0BE839F3880D440C0C1525DC0CBB251C0FBCBEEC9C3D440C04337FB03E5B251C0336E6AA0F9D440C00458E4D70FB351C0444DF4F928D540C01D39D21918B351C0CB86359545D540C0B72572C119B351C0EAAF575870D540C026E318C91EB351C0E3C4573B8AD540C0A47213B534B351C01A8BA6B393D540C0D1CB28965BB351C0812040868ED540C0EA4141295AB351C032AD4D637BD540C0D66EBBD05CB351C06518778368D540C0DDB3AED172B351C098BED7101CD540C06C770FD07DB351C04792205C01D540C063EDEF6C8FB351C0EF74E789E7D440C0139D6516A1B351C084674293C4D440C06D567DAEB6B351C0CFA3E2FF8ED440C0FA4674CFBAB351C04E452A8C2DD440C0399D64ABCBB351C0FDD8243FE2D340C0E9B7AF03E7B351C08BFED0CC93D340C04CE141B3EBB351C0D575A8A624D340C0CBD58F4DF2B351C007EE409DF2D240C07D04FEF0F3B351C07D08AA46AFD240C0840F255AF2B351C0F981AB3C81D240C0AA9ECC3FFAB351C019E6046D72D240C060E4654D2CB451C0828C800A47D240C039984D8061B451C01EDE736039D240C0BD5296218EB451C0B64DF1B8A8D240C0EC8A19E1EDB451C0527FBDC282D340C0CD04C3B986B551C0FD84B35BCBD440C04F3FA88B14B651C095B6B8C667D440C0F4F8BD4D7FB751C01DAD6A4947D340C04FAC53E57BB751C0C15774EB35D340C090300C5872B751C0890CAB7823D340C09F8EC70C54B751C09B5434D6FED240C00514EAE923B751C010751F80D4D240C0C382FB010FB751C0D3838252B4D240C0C05E61C1FDB651C011C7BAB88DD240C014B35E0CE5B651C0D1E80E6267D240C0D1CABDC0ACB651C00168942EFDD140C0B2A19BFD81B651C0A6D24F38BBD140C05B40683D7CB651C0A1F831E6AED140C0232C2AE274B651C05CAE7E6C92D140C0EC3191D26CB651C0AB96749483D140C06D75392520B651C01D56B8E523D140C0F16778B306B651C0AAB5300BEDD040C0548EC9E2FEB551C06DAD2F12DAD040C0E90B21E7FDB551C01286014BAED040C0BC2363B5F9B551C031B610E4A0D040C0E8154F3DD2B551C0A31D37FC6ED040C0EC134031B2B551C0062B4EB516D040C02A37514B73B551C0B01F628385CF40C0E8DD585018B551C07F2F8507CDCE40C08FE4F21FD2B451C059BF99982ECE40C07D5C1B2AC6B451C0800EF3E505CE40C0F2ED5D83BEB451C036EA211ADDCD40C0F6D1A92B9FB451C0F2B0506B9ACD40C093AB58FCA6B451C0DA37F7578FCD40C0C5AEEDED96B451C0D15AD1E638CD40C0D7F9B7CB7EB451C0AB7B6473D5CC40C02D211FF46CB451C07D1F0E12A2CC40C0A0A52BD846B451C0DD0BCC0A45CC40C0C2853C821BB451C045F30016F9CB40C059DDEA39E9B351C03674B33F50CC40C0AAF3A8F8BFB351C06CEA3C2AFECB40C08143A852B3B351C0164CFC51D4CB40C0C1AA7AF99DB351C05245F12A6BCB40C0726E13EE95B351C093E34EE960CB40C06E19709692B351C0ACFF73982FCB40C05111A7936CB351C01EC6A4BF97CA40C0E4BCFF8F13B351C009E066F162C940C0F12E17F19DB251C0922232ACE2C940C0CE1B278579B251C08CBCAC8905CA40C0FC6D4F90D8B151C0CCB56801DAC840C00ED76A0F7BB151C0D95C35CF11C940C0BFF2203D45B151C0D3A57F492AC940C001BF469220B151C0DAE731CA33C940C05664744012B151C0B7627FD93DC940C0F59F353FFEB051C0842BA0504FC940C0713C9F01F5B051C08A05BEA25BC940C0C576F700DDB051C09A7CB3CD8DC940C0
2	Cerrillos	0106000020E6100000010000000103000000010000003000000042EA76F695AD51C0D49D279EB3BD40C07B2FBE688FAD51C040F67AF7C7BD40C0AC8BDB6800AD51C08C497F2F85BD40C028637C98BDAC51C092CCEA1D6EBD40C06DC83F3388AC51C0910DA48B4DBD40C0EB724A404CAC51C00AA0185932BD40C050FEEE1D35AC51C0C614AC7136BD40C0C87DAB75E2AB51C05DFA97A432BD40C0E7E44526E0AB51C0D2AB014A43BD40C004CAA65CE1AB51C02FA3586E69BD40C0D6E429ABE9AB51C039639813B4BD40C0BF47FDF50AAC51C0A7E7DD5850BE40C0062E8F3523AC51C0A4FFE55AB4BE40C048A5D8D138AC51C08FFD2C9622BF40C0D4D51D8B6DAC51C0DA70581AF8BF40C034BA83D899AC51C08FC4CBD3B9C040C02FF834272FAD51C0EEE87FB916C340C0C896E5EB32AD51C0DA0418963FC340C0826F9A3E3BAD51C0DC291DACFFC340C04F78094E7DAE51C022718FA50FC340C04643C6A354AE51C0E014562AA8C240C01475E61E12AE51C0033E3F8C10C240C0209BE447FCAD51C0FC36C478CDC140C027BF45274BAE51C02EE411DC48C140C0B0A9F3A8F8AE51C0CD565EF23FC140C0774CDD955DAF51C0FDF7E0B54BC140C0F86F5E9CF8AE51C07444BE4BA9BF40C098FC4FFEEEAE51C07842AF3F89BF40C0F4FA93F8DCAE51C054E1CFF066BF40C012DDB3AED1AE51C0DEC7D11C59BF40C08A5B0531D0AE51C0F1F09E03CBBD40C0E1B6B6F0BCAE51C0E9633E20D0BD40C0889CBE9EAFAE51C08944A165DDBD40C031B610E4A0AE51C004FEF0F3DFBD40C005508C2C99AE51C0247F30F0DCBD40C0A0504F1F81AE51C0774EB340BBBD40C0EE04FBAF73AE51C04696CCB1BCBD40C0D4D2DC0A61AE51C076374F75C8BD40C0E1CE85915EAE51C0309C6B98A1BD40C01EFE9AAC51AE51C0836BEEE87FBD40C0984C158C4AAE51C051A3906456BD40C0FF791A3048AE51C02043C70E2ABD40C0124A5F0839AE51C0938E72309BBC40C0CA1B60E63BAE51C08F39CFD897BC40C00261A75835AE51C076A911FA99BC40C0B98D06F016AE51C0E65C8AABCABC40C00E2DB29DEFAD51C072FBE59315BD40C042EA76F695AD51C0D49D279EB3BD40C0
3	Cerro Navia	0106000020E61000000100000001030000000100000045000000FB7953910AAE51C00EF62686E4B440C0DB6AD619DFAD51C02E7079AC19B540C059A31EA2D1AD51C04260E5D022B540C09A95ED43DEAD51C079E57ADB4CB540C061A417B5FBAD51C024B891B245B640C06ABC749318AE51C05567B5C01EB740C0A2D3F36E2CAE51C0EB39E97DE3B740C0CA1B60E63BAE51C01E8D43FD2EB840C089CE328B50AE51C09B9141EE22B840C01AE0826C59AE51C03271AB2006B840C0F549EEB089AE51C0CBA145B6F3B740C0C22FF5F3A6AE51C04E7ADFF8DAB740C0944DB9C2BBAE51C015E46723D7B740C09850C1E105AF51C09BAF928FDDB740C0A0E238F06AAF51C09626A5A0DBB740C0E8F692C668AF51C0744694F606B740C04B5645B8C9AF51C07E8CB96B09B740C0494BE5ED08B051C0CE8B135FEDB640C0459BE3DC26B051C0894160E5D0B640C00B28D4D347B051C081CB63CDC8B640C078B471C45AB051C06765FB90B7B640C0CADDE7F868B051C07A6CCB80B3B640C0520ABABDA4B051C0A297512CB7B640C0F085C954C1B051C0213EB0E3BFB640C0A0353FFED2B051C04548DDCEBEB640C0A8E507AEF2B051C0EE5EEE93A3B640C0861C5BCF10B151C0D44334BA83B640C006F7031E18B151C0954737C2A2B640C08CDCD3D51DB151C082A8FB00A4B640C0F25D4A5D32B151C02BDCF29194B640C0E9EDCF4543B151C065389ECF80B640C005DCF3FC69B151C04FAC53E57BB640C0A67EDE54A4B151C0632827DA55B640C05BD1E638B7B151C0EF59D76839B640C0F8FBC56CC9B151C0782AE09EE7B540C058552FBFD3B151C053B29C84D2B540C0C2DA183BE1B151C03CA1D79FC4B540C01D91EF52EAB151C0F31E679AB0B540C0E2C96E66F4B151C07098689082B540C04F1F813FFCB151C0BC934F8F6DB540C00B60CAC001B251C0FBC9181F66B540C0287CB60E0EB251C08E5A61FA5EB540C0D4B9A29410B251C01825E82FF4B440C0706072A3C8B151C0DA56B3CEF8B440C020ED7F80B5B151C04354E1CFF0B440C0098B8A389DB151C0F17EDC7EF9B440C0B01F628385B151C06FA0C03BF9B440C0EC34D25279B151C02AE109BDFEB440C09198A0866FB151C076FF58880EB540C01F86562767B151C0FD32182312B540C09AEB34D252B151C051D845D103B540C0F015DD7A4DB151C0562DE92807B540C0E561A1D634B151C04AB3791C06B540C0BCAFCA85CAB051C077A22424D2B440C06E6AA0F99CB051C0E107E753C7B440C0B9895A9A5BB051C03CA41820D1B440C018B325AB22B051C0F085C954C1B440C00BD5CDC5DFAF51C074B515FBCBB440C0C90391459AAF51C08D45D3D9C9B440C08B70935165AF51C0B308C556D0B440C0C43E011423AF51C0FA97A432C5B440C0A33CF372D8AE51C028D192C7D3B440C0AB5B3D27BDAE51C01D740987DEB440C093DFA293A5AE51C02828452BF7B440C0C5E2378595AE51C06E6C76A4FAB440C01C7920B248AE51C0EBC891CEC0B440C02219726C3DAE51C0F19C2D20B4B440C0E4F90CA837AE51C057B3CEF8BEB440C0FB7953910AAE51C00EF62686E4B440C0
4	Conchalí	0106000020E610000001000000010300000001000000210000004F75C8CD70AA51C09335EA211AB340C031074147ABAA51C0B0C91AF510B340C043ACFE08C3AA51C0DD7D8E8F16B340C0AB3E575BB1AA51C0E4F90CA837B340C07D073F7100AB51C09A7D1EA33CB340C0E607AEF204AB51C00ED8D5E429B340C077A04E7974AB51C08CF84ECC7AB340C0F30181CEA4AB51C084D9041896B340C0492EFF21FDAB51C05AA148F773B240C0C85F5AD427AC51C0683EE76ED7B140C064247B849AAC51C0EB1C03B2D7AF40C06D533C2EAAAC51C05051F52B9DAF40C0653733FAD1AC51C08EE733A0DEAE40C0E4BA29E5B5AC51C0DAFF006BD5AE40C02384471B47AC51C04582A966D6AE40C05985CD0017AC51C063B83A00E2AE40C0F33E8EE6C8AB51C0CA367007EAAE40C014596B28B5AB51C0A35C1ABFF0AE40C024D40CA9A2AB51C0268C6665FBAE40C0D237691A14AB51C072FA7ABE66AF40C079AF5A99F0AA51C06E30D46185AF40C0F511F8C3CFAA51C08EEBDFF599AF40C075594C6C3EAA51C0EB909BE106B040C07E8CB96B09AA51C022E2E65432B040C0FF1F274C18AA51C0976F7D586FB040C00B630B410EAA51C00BD3F71A82B140C09D103AE812AA51C036B05582C5B140C0CE16105A0FAA51C0B63176C24BB240C0B70BCD751AAA51C09563B2B8FFB240C09E7B0F971CAA51C0B8054B7501B340C032772D211FAA51C0CC46E7FC14B340C0809F71E140AA51C084B7072120B340C04F75C8CD70AA51C09335EA211AB340C0
5	El Bosque	0106000020E6100000010000000103000000010000001D0000007217618A72AA51C0F56569A7E6CA40C055C1A8A44EAB51C01D75745C8DCA40C08BC6DADFD9AC51C027DC2BF356C940C0390F27309DAC51C05CE674594CC840C0B8CCE9B298AC51C085EE92382BC840C0516B9A779CAC51C09204E10A28C840C0336C94F59BAC51C0484E266E15C840C03C139A2496AC51C000581D39D2C740C046EBA86A82AC51C0B6F468AA27C740C0D333BDC458AC51C059A5F44C2FC740C016A243E048AC51C03604C765DCC640C0280B5F5FEBAB51C09545611745C540C0AC5791D101AC51C07FDC7EF964C540C0F4311F10E8AB51C0795A7EE02AC540C0008FA850DDAB51C0AC5791D101C540C054E3A59BC4AA51C0849ECDAACFC540C0973AC8EBC1AA51C0809A5AB6D6C540C0D218ADA3AAAA51C0FDC1C073EFC540C0AE2AFBAE08AA51C0583A1F9E25C640C04374081C09AA51C00D8AE6012CC640C01A36CAFACDA951C03927F6D03EC640C07E1B62BCE6A951C0D7A3703D0AC740C0FF774485EAA951C037E0F3C308C740C0B680D07AF8A951C0EF38454772C740C0F01989D008AA51C041BB438A01C840C046239F573CAA51C00795B88E71C940C06E68CA4E3FAA51C0DC65BFEE74C940C04CFDBCA948AA51C047AD307DAFC940C07217618A72AA51C0F56569A7E6CA40C0
6	Estación Central	0106000020E61000000100000001030000000100000031000000BB48A12C7CAB51C0E23AC61517B940C0B284B53176AB51C05649641F64B940C07D5D86FF74AB51C0BDA94885B1B940C044F8174163AB51C0088ECBB8A9B940C0C24D469561AB51C0E9297288B8B940C0821ABE8575AB51C02444F98216BC40C095D6DF1280AB51C049BC3C9D2BBC40C00937195586AB51C04A5E9D6340BC40C0FD4CBD6E11AB51C05D3123BC3DBC40C0102043C70EAB51C0DC679599D2BC40C06BB933130CAB51C0A1BAB9F8DBBC40C0F31DFCC401AB51C083BEF4F6E7BC40C0C956975302AB51C07E3B8908FFBC40C0A452EC681CAB51C07FA31D37FCBC40C0DBA337DC47AB51C02E02637D03BD40C0AA656B7D91AB51C08A1D8D43FDBC40C031B3CF6394AB51C01C28F04E3EBD40C0DA54DD239BAB51C05CAFE94141BD40C0E60297C79AAB51C0E84EB0FF3ABD40C0C87DAB75E2AB51C05DFA97A432BD40C050FEEE1D35AC51C0C614AC7136BD40C0EB724A404CAC51C00AA0185932BD40C06DC83F3388AC51C0910DA48B4DBD40C028637C98BDAC51C092CCEA1D6EBD40C0AC8BDB6800AD51C08C497F2F85BD40C07B2FBE688FAD51C040F67AF7C7BD40C042EA76F695AD51C0D49D279EB3BD40C00E2DB29DEFAD51C072FBE59315BD40C0B98D06F016AE51C0E65C8AABCABC40C00261A75835AE51C076A911FA99BC40C0390D51853FAE51C007D2C5A695BC40C0E44A3D0B42AE51C0B9E34D7E8BBC40C0083E062B4EAE51C022E17B7F83BC40C00B293FA9F6AE51C057B5A4A31CBC40C049861C5BCFAE51C05875560BECBB40C0CCB22781CDAE51C00C3F389F3ABA40C08C868C47A9AD51C096CCB1BCABBA40C087C3D2C08FAD51C01E34BBEEADBA40C087A3AB7477AD51C08C868C47A9BA40C0FDA02E5228AD51C00A85083884BA40C0991249F432AD51C0B35C363AE7B940C0A054FB743CAD51C08600E0D8B3B940C0D9D0CDFE40AD51C03DD68C0C72B940C088821953B0AC51C07E6E68CA4EB940C0072461DF4EAC51C0BC5983F755B940C045D8F0F44AAC51C0E3344415FEB840C06473D53C47AC51C014B35E0CE5B840C09624CFF57DAB51C08ECA4DD4D2B840C0BB48A12C7CAB51C0E23AC61517B940C0
12	La Pintana	0106000020E610000001000000010300000001000000210000006EF9484A7AA851C0E4BED53A71C740C0CEC7B5A162A851C03881E9B46EC740C0BE1248895DA851C00305DEC9A7C740C03BA6EECA2EA751C0F1A1444B1EC740C0E50AEF7211A751C0F1475167EEC740C0B6114F7633A751C0D02A33A5F5C740C0793D98141FA751C0D21A834E08C940C07D073F7100A751C029B3412619CB40C00CAEB9A3FFA651C04B21904B1CCB40C049F7730AF2A651C0C6A6954220CB40C0FC56EBC4E5A651C05C397B67B4CB40C028BA2EFCE0A651C0397F130A11CC40C047551344DDA651C0FE80070610CC40C052616C21C8A651C00A4966F50ECD40C0450E1137A7A751C0983270404BCD40C0554D10751FA851C019E3C3EC65CD40C0F33D23111AA851C0261AA4E029CE40C083328D2617A851C09A94826E2FCF40C0B341261939A851C094BDA59C2FD040C046239F573CA851C00150C58D5BD040C0C72B103D29A951C04626E0D748D040C022C2BF081AA951C0D481ACA756CF40C0A51133FB3CA951C01975ADBD4FCF40C0624CFA7B29A951C09E44847F11CE40C0404D2D5BEBAA51C03E096CCEC1CD40C0F5A0A014ADAA51C0BAA3FFE55ACC40C0B70A62A06BAA51C0CF4BC5C6BCCA40C04CFDBCA948AA51C047AD307DAFC940C06E68CA4E3FAA51C0DC65BFEE74C940C046239F573CAA51C00795B88E71C940C0F01989D008AA51C041BB438A01C840C0FF774485EAA951C037E0F3C308C740C06EF9484A7AA851C0E4BED53A71C740C0
33	San Ramón	0106000020E610000001000000010300000001000000130000005116BEBED6A851C03E07962364C240C0A453573ECBA851C0B3CF639467C240C00473F4F8BDA851C04F3E3DB665C240C073F6CE68ABA851C0355F251FBBC340C017D86322A5A851C0A1BDFA78E8C340C0C63368E89FA851C026378AAC35C440C001158E2095A851C05853591476C540C070B20DDC81A851C01E1840F850C640C0CEC7B5A162A851C03881E9B46EC740C06EF9484A7AA851C0E4BED53A71C740C07E1B62BCE6A951C0D7A3703D0AC740C0A01B9AB2D3A951C0AE122C0E67C640C0A98592C9A9A951C0711E4E603AC540C05C1C959BA8A951C0E7E099D024C540C07E8AE3C0ABA951C029E78BBD17C540C06F2D93E178A951C0971AA19FA9C340C0E256410C74A951C021CD58349DC340C02654707841A951C0CB83F41439C240C05116BEBED6A851C03E07962364C240C0
7	Huechuraba	0106000020E6100000010000000103000000010000009800000015AC71361DAC51C0E6CAA0DAE0AE40C03F8D7BF31BAC51C01B9E5E29CBAE40C0A8A78FC01FAC51C0E597C11891AE40C0DFC4909C4CAC51C0CE380D5185AD40C0B66801DA56AC51C049A297512CAD40C0E19A3BFA5FAC51C08881AE7D01AD40C02A3BFDA02EAC51C016DBA4A2B1AC40C02C836A8313AC51C0C153C8957AAC40C003249A4011AC51C0A164726A67AC40C0CDAB3AAB05AC51C0826F9A3E3BAC40C08E588B4F01AC51C073D53C47E4AB40C07429AE2AFBAB51C0077DE9EDCFAB40C090696D1ADBAB51C08DB7955E9BAB40C0B115342DB1AB51C08EE55DF580AB40C024809BC58BAB51C09C53C90050AB40C008E9297288AB51C0304CA60A46AB40C0E54691B586AB51C015E63DCE34AB40C0BB9C121093AB51C0691D554D10AB40C017EFC7ED97AB51C086C8E9EBF9AA40C06728EE7893AB51C0B3B794F3C5AA40C006B8205B96AB51C09E25C808A8AA40C0DFA9807B9EAB51C0063065E080AA40C0C90391459AAB51C0EE7C3F355EAA40C0349D9D0C8EAB51C0EB8F300C58AA40C08D7A884677AB51C0FE28EACC3DAA40C08FDFDBF467AB51C0D4449F8F32AA40C0522CB7B41AAB51C0081EDFDE35AA40C04D69FD2D01AB51C0D7C3978922AA40C00E10CCD1E3AA51C0F2EF332E1CAA40C04818062CB9AA51C095490D6D00AA40C006D50627A2AA51C020EF552B13AA40C02429E96168AA51C0C154336B29AA40C0CFF8BEB854AA51C0749A05DA1DAA40C06380441328AA51C023F3C81F0CAA40C0B45549641FAA51C04D86E3F90CAA40C047E6913F18AA51C096EB6D3315AA40C0567E198C11AA51C01E8D43FD2EAA40C0787B1002F2A951C02906483481AA40C0EE3D5C72DCA951C0B4C876BE9FAA40C0F8C43A55BEA951C0E90FCD3CB9AA40C0C7BB2363B5A951C060915F3FC4AA40C07E569929ADA951C0B7291E17D5AA40C0D2C77C40A0A951C0E8A04B38F4AA40C06B63EC8497A951C0ED80EB8A19AB40C0F7E80DF791A951C0E67805A227AB40C029CFBC1C76A951C0CC0BB08F4EAB40C0522B4CDF6BA951C0CF66D5E76AAB40C0D5230D6E6BA951C0FC372F4E7CAB40C04276DEC666A951C03753211E89AB40C0A4E36A6457A951C065A9F57EA3AB40C0FE45D09849A951C0F6285C8FC2AB40C0639AE95E27A951C0586FD40AD3AB40C08787307E1AA951C0C0046EDDCDAB40C0F86C1D1CECA851C09A7B48F8DEAB40C0D00A0C59DDA851C02EC55565DFAB40C0637B2DE8BDA851C02A029CDEC5AB40C06614CB2DADA851C0603DEE5BADAB40C073D9E89C9FA851C0070951BEA0AB40C011C7BAB88DA851C05B7A34D593AB40C065389ECF80A851C09357E71890AB40C09FC893A46BA851C07FA1478C9EAB40C0FE28EACC3DA851C01C78B5DC99AB40C05837DE1D19A851C02F34D769A4AB40C059315C1D00A851C05CCB64389EAB40C0198D7C5EF1A751C0F01472A59EAB40C03F575BB1BFA751C0A453573ECBAB40C0338CBB41B4A751C02A1F82AAD1AB40C04CFF9254A6A751C0FF23D3A1D3AB40C0350873BB97A751C0E4DA5031CEAB40C0FF5BC98E8DA751C07E9065C1C4AB40C0BDE47FF277A751C09D11A5BDC1AB40C015C5ABAC6DA751C0D522A298BCAB40C044BE4BA94BA751C060200890A1AB40C00475CAA31BA751C07D9752978CAB40C05EF1D4230DA751C0C3F2E7DB82AB40C06C96CB46E7A651C087A3AB7477AB40C04DD87E32C6A651C0CCB392567CAB40C009A52F849CA651C0A12DE7525CAB40C0C57421567FA651C03C4B901150AB40C04AD235936FA651C09E40D82956AB40C080F0A1444BA651C0B247A81952AB40C0DDD1FF722DA651C0FF428F183DAB40C0F7C9518028A651C0BC02D19332AB40C0F817416326A651C047E9D2BF24AB40C00A80F10C1AA651C0BEA4315A47AB40C04982700514A651C012842BA050AB40C08597E0D407A651C0D481ACA756AB40C059C345EEE9A551C0857CD0B359AB40C01A53B0C6D9A551C0F33CB83B6BAB40C08350DEC7D1A551C07F164B917CAB40C04AEEB089CCA551C00820B58993AB40C01D3A3DEFC6A551C0682101A3CBAB40C047938B31B0A551C0492A53CC41AC40C006A1BC8FA3A551C04B1DE4F560AC40C0A7B393C151A551C02D431CEBE2AC40C07C9BFEEC47A551C004013274ECAC40C03EE76ED74BA551C0B64C86E3F9AC40C0E202D0285DA551C0A46C91B41BAD40C0C153C8957AA551C03B8C497F2FAD40C0ABCDFFAB8EA551C0A3C9C51858AD40C0AEA0698995A551C0DBF7A8BF5EAD40C0B0E42A16BFA551C0EA92718C64AD40C00839EFFFE3A551C09FCBD42478AD40C069ACFD9DEDA551C0ACCABE2B82AD40C02578431A15A651C000581D39D2AD40C0FC389A232BA651C0BBD23252EFAD40C06B2DCC423BA651C0D0D2156C23AE40C09337C0CC77A651C0B0FF3A376DAE40C02654707841A651C067B62BF4C1AE40C0EE258DD13AA651C0A626C11BD2AE40C045BB0A293FA651C0B153AC1A84AF40C02C11A8FE41A651C04BAB21718FAF40C044DB317557A651C0E36C3A02B8AF40C0F75AD07B63A651C0710514EAE9AF40C01E6CB1DB67A651C0060E68E90AB040C08A3C49BA66A651C0BC79AA436EB040C0E21FB6F468A651C06AC18BBE82B040C028B517D176A651C0AF3F89CF9DB040C0E9B81AD995A651C0E65C8AABCAB040C0A10F96B1A1A651C0A1A3552DE9B040C010E7E104A6A651C099840B7904B140C000FE2955A2A651C0A051BAF42FB140C0DA3A38D89BA651C03526C45C52B140C02BDCF29194A651C0E2395B4068B140C032CA332F87A651C0CA17B49080B140C0DDB6EF517FA651C083F6EAE3A1B140C060C9552C7EA651C048FE60E0B9B140C0FF243E7782A651C0A2B77878CFB140C0A1A17F828BA651C067F3380CE6B140C05F43705CC6A651C017F3734353B240C0FE261422E0A651C0AEBA0ED594B240C0840F255AF2A651C0978BF84ECCB240C0D1AFAD9FFEA651C0118B187618B340C03C4F3C670BA751C0B2135E8253B340C09D2ADF3312A751C0C8B5A1629CB340C0A3CD716E13A751C07AA9D898D7B340C064213A048EA751C09B5AB6D617B340C087A2409FC8A751C0C9AB730CC8B240C01C23D923D4A751C05EBBB4E1B0B240C097AE601BF1A751C05CAB3DEC85B240C0B2D6506A2FA851C038F3AB3940B240C0D655815A0CA951C0DEAB5626FCB040C02481069B3AA951C050DF32A7CBB040C01749BBD1C7A951C0B80721205FB040C0ADBF2500FFA951C018EDF1423AB040C06405BF0D31AA51C098874CF910B040C0902FA182C3AA51C0BFF4F6E7A2AF40C079AF5A99F0AA51C06E30D46185AF40C0D237691A14AB51C072FA7ABE66AF40C024D40CA9A2AB51C0268C6665FBAE40C0F33E8EE6C8AB51C0CA367007EAAE40C015AC71361DAC51C0E6CAA0DAE0AE40C0
8	Independencia	0106000020E610000001000000010300000001000000290000009D137B681FAA51C0E23AC61517B340C042942F6821AA51C04A0A2C8029B340C0DE02098A1FAA51C048A8195245B340C093E4B9BE0FAA51C05E49F25CDFB340C091B41B7DCCA951C061C1FD8007B440C0BAF94674CFA951C0651C23D923B440C0D960E124CDA951C04DC0AF9124B440C08BA9F413CEA951C00E83F92B64B440C08202EFE4D3A951C0CD936B0A64B440C0ED9E3C2CD4A951C0950D6B2A8BB440C094A12AA6D2A951C066BCADF4DAB440C08E93C2BCC7A951C078279F1EDBB440C0B70C384BC9A951C0D3872EA86FB540C00E4E44BFB6A951C08CDB68006FB540C0166D8E739BA951C005C58F3177B540C0731074B4AAA951C05E48878730B640C07347FFCBB5A951C0D5928E7230B740C027F8A6E9B3A951C083F755B950B740C03526C45C52AA51C0912BF52C08B740C0C7F2AE7AC0AA51C08BC058DFC0B640C069FD2D01F8AA51C07120240B98B640C065A88AA9F4AA51C06859F78F85B640C08A03E8F7FDAA51C00A68226C78B640C0F67B629D2AAB51C0B51B7DCC07B640C02DCDAD1056AB51C0BAF605F4C2B540C081785DBF60AB51C0DD5ED218ADB540C012A452EC68AB51C0C173EFE192B540C0B56E83DA6FAB51C0B14D2A1A6BB540C03F8F519E79AB51C09E245D33F9B440C02F14B01D8CAB51C093C49272F7B340C02EAC1BEF8EAB51C0A91611C5E4B340C0F30181CEA4AB51C084D9041896B340C077A04E7974AB51C08CF84ECC7AB340C0E607AEF204AB51C00ED8D5E429B340C07D073F7100AB51C09A7D1EA33CB340C0AB3E575BB1AA51C0E4F90CA837B340C043ACFE08C3AA51C0DD7D8E8F16B340C031074147ABAA51C0B0C91AF510B340C0809F71E140AA51C084B7072120B340C05F45460724AA51C0F60D4C6E14B340C09D137B681FAA51C0E23AC61517B340C0
9	La Cisterna	0106000020E6100000010000000103000000010000001300000046B3B27DC8A951C065FF3C0D18C640C01A36CAFACDA951C03927F6D03EC640C04374081C09AA51C00D8AE6012CC640C0AE2AFBAE08AA51C0583A1F9E25C640C0D218ADA3AAAA51C0FDC1C073EFC540C0973AC8EBC1AA51C0809A5AB6D6C540C054E3A59BC4AA51C0849ECDAACFC540C08C31B08EE3AB51C0492EFF21FDC440C0DBA6785C54AB51C011001C7BF6C240C02C280CCA34AB51C08655BC9179C240C08E3BA583F5AA51C0F910548D5EC140C08CDCD3D51DAA51C0390B7BDAE1C140C02654707841A951C0CB83F41439C240C0E256410C74A951C021CD58349DC340C06F2D93E178A951C0971AA19FA9C340C07E8AE3C0ABA951C029E78BBD17C540C05C1C959BA8A951C0E7E099D024C540C0A98592C9A9A951C0711E4E603AC540C046B3B27DC8A951C065FF3C0D18C640C0
10	La Florida	0106000020E610000001000000010300000001000000D900000055336B29209C51C05BCD3AE3FBBE40C0566133C0059C51C0AC8BDB6800BF40C0759483D9049C51C0C2DCEEE53EBF40C049145AD6FD9B51C0BDFBE3BD6ABF40C04A969350FA9B51C0B5E21B0A9FBF40C08B51D7DAFB9B51C0C80C54C6BFBF40C0D50792770E9C51C09B00C3F2E7BF40C03F8D7BF31B9C51C0E658DE550FC040C00DE4D9E55B9C51C07E198C1189C040C04B2025766D9C51C0265305A392C040C0CC07043A939C51C0DB6E826F9AC040C0A4198BA6B39C51C0EB8EC536A9C040C081CEA44DD59C51C07C4276DEC6C040C070D1C952EB9C51C053060E68E9C040C0FCDEA63FFB9C51C0116E32AA0CC140C05DC0CB0C1B9D51C01F49490F43C140C082E7DEC3259D51C0632B685A62C140C096ED43DE729D51C03A3FC571E0C140C0611A868F889D51C055F65D11FCC140C0E61F7D93A69D51C0B83CD68C0CC240C017F549EEB09D51C0CB2C42B115C240C017467A51BB9D51C0527DE71725C240C0CB4A9352D09D51C05F24B4E55CC240C0921FF12BD69D51C080643A747AC240C02A70B20DDC9D51C0C2120F289BC240C08EEA7420EB9D51C04C89247A19C340C06B990CC7F39D51C0CCD1E3F736C340C041EF8D21009E51C05930F14751C340C08597E0D4079E51C098BD6C3B6DC340C0AFCC5B751D9E51C0AE669DF17DC340C0CBD765F84F9E51C09544F64196C340C0525F96766A9E51C05C397B67B4C340C0FD9FC37C799E51C03F7100FDBEC340C01C5E10919A9E51C074266DAAEEC340C01A3048FAB49E51C0705CC64D0DC440C0DD7BB8E4B89E51C07D78962023C440C0B9A5D590B89E51C0E8DCED7A69C440C02C9B3924B59E51C02FE065868DC440C04E098849B89E51C0A85489B2B7C440C023F77475C79E51C0C43F6CE9D1C440C046443179039F51C07995B54DF1C440C08EACFC32189F51C0F16778B306C540C06E14596B289F51C035CF11F92EC540C09FCC3FFA269F51C0D4D2DC0A61C540C04FADBEBA2A9F51C0909E228788C540C0EB5223F4339F51C0F850A2258FC540C046408523489F51C05725917D90C540C09F7422C1549F51C0460BD0B69AC540C0624B8FA67A9F51C06D533C2EAAC540C0C03C64CA879F51C02D98F8A3A8C540C058AD4CF8A59F51C0295AB91798C540C01FF30181CE9F51C04B77D7D990C540C0D9E89C9FE29F51C07993DFA293C540C074266DAAEE9F51C04B94BDA59CC540C0800EF3E505A051C002D71533C2C540C0191BBAD91FA051C0302DEA93DCC540C03430F2B226A051C069ACFD9DEDC540C00DDE57E542A051C095607138F3C540C0A260C614ACA051C04AB72572C1C540C0761A69A9BCA051C0BAD91F28B7C540C04DF8A57EDEA051C01C78B5DC99C540C06E693524EEA051C05CAE7E6C92C540C0C879FF1F27A151C0D4298F6E84C540C057B1F84D61A151C0AE669DF17DC540C0B77EFACF9AA151C0D15966118AC540C0BDE0D39CBCA151C0265646239FC540C0990D32C9C8A151C035255987A3C540C0D192C7D3F2A151C08DD47B2AA7C540C07CD3F4D901A251C05ED5592DB0C540C09AEFE0270EA251C0679C86A8C2C540C015C616821CA251C06B48DC63E9C540C0C15774EB35A251C0E2E6543200C640C0BFD53A7139A251C01E3691990BC640C014CFD90242A251C08318E8DA17C640C090F63FC05AA251C0A62897C62FC640C0130CE71A66A251C09DB81CAF40C640C05B0C1EA67DA251C0A417B5FB55C640C01D8F19A88CA251C0355D4F745DC640C0FF9254A698A251C0100874266DC640C0FFAF3A72A4A251C0F4A78DEA74C640C032923D42CDA251C07C2C7DE882C640C018D1764CDDA251C03C139A2496C640C08F386403E9A251C06CCB80B394C640C04A4563EDEFA251C0A0A4C00298C640C019761893FEA251C068B0A9F3A8C640C0338B506C05A351C018265305A3C640C09B5775560BA351C0B75ED38382C640C02C836A8313A351C0D5264EEE77C640C0AB5D13D21AA351C0F04C689258C640C0834F73F222A351C0828C800A47C640C0A185048C2EA351C0E99C9FE238C640C0C1745AB741A351C0F1D8CF6229C640C009C03FA54AA351C0F931E6AE25C640C0C139234A7BA351C0A182C30B22C640C021567F8461A451C079060DFD13C640C0B4B0A71DFEA351C0A7CEA3E2FFC640C0AB5E7EA7C9A351C09EB4705985C740C07E8AE3C0ABA351C08E93C2BCC7C740C04819710168A551C0D80DDB1665C840C09599D2FA5BA551C0684128EFE3C840C09DF17D71A9A551C0E86C01A1F5C840C044A67C08AAA551C068925852EEC840C084D89942E7A551C063F20698F9C840C0826F9A3E3BA651C002A08A1BB7C840C009C03FA54AA651C07DEBC37AA3C840C029780AB952A651C0C79BFC169DC840C00727A25F5BA651C0C8CF46AE9BC840C025917D9065A651C0390F27309DC840C081B4FF01D6A651C06DE179A9D8C840C0793D98141FA751C0D21A834E08C940C0B6114F7633A751C0D02A33A5F5C740C0E50AEF7211A751C0F1475167EEC740C0C66B5ED559A751C0533D997FF4C540C0F032C34659A751C0C74CA25EF0C540C0828C800A47A751C0F30016F9F5C540C0BB0F406A13A751C0F29881CAF8C540C03271AB2006A751C0494A7A185AC340C0651C23D923A751C0AB22DC6454C140C0E2AE5E4546A751C0986DA7AD11C140C0D8F4A0A014A751C0DEE522BE13C140C057EE056685A651C0EB353D2828C140C00F2A711DE3A551C08542041C42C140C012DA722EC5A551C0B517D1764CC140C0520ABABDA4A551C05930F14751C140C0BB9C121093A551C0E146CA1649C140C009FEB7921DA551C065FB90B75CC140C00BD5CDC5DFA451C0E08096AE60C140C062821ABE85A451C0A724EB7074C140C0EB55647440A451C037363B527DC140C0B876A22424A451C064CDC82077C140C0A92EE06586A351C095F3C5DE8BC140C0D2FE0758ABA251C0D597A59D9AC140C0E4DBBB067DA251C0AD4F39268BC140C0AA0B789961A251C0AF7D01BD70C140C0A0353FFED2A151C0161406651AC140C058FE7C5BB0A151C03ACD02ED0EC140C01A8BA6B393A151C022718FA50FC140C0711DE38A8BA151C009C4EBFA05C140C01D041DAD6AA151C004763579CAC040C0DA38622D3EA151C0997FF44D9AC040C0FF3C0D1824A151C0A872DA5372C040C0ADDF4C4C17A151C0A81B28F04EC040C0240D6E6B0BA151C0083BC5AA41C040C06DE7FBA9F1A051C04CFA7B293CC040C0FC5069C4CCA051C02BA391CF2BC040C0EE5EEE93A3A051C063B48EAA26C040C0158E209562A051C03C32569BFFBF40C0056B9C4D47A051C058C6866EF6BF40C0A62897C62FA051C006D49B51F3BF40C0FF08C38025A051C0C47C7901F6BF40C06A6B44300EA051C09A232BBF0CC040C01AE1ED4108A051C0D925AAB706C040C0EFCB99ED0AA051C0FA08FCE1E7BF40C09CA5643909A051C0850662D9CCBF40C00B46257502A051C07C0BEBC6BBBF40C0BBD573D2FB9F51C096CFF23CB8BF40C0E3FDB8FDF29F51C05BD1E638B7BF40C0840CE4D9E59F51C0A9BF5E61C1BF40C0E107E753C79F51C0BFD6A546E8BF40C0F321A81ABD9F51C0628731E9EFBF40C07CB43863989F51C049F7730AF2BF40C06589CE328B9F51C08159A148F7BF40C03FAC376A859F51C0BEDC274701C040C0E10B93A9829F51C08FC6A17E17C040C0C2A1B778789F51C02A1E17D522C040C02B51F696729F51C04E2844C021C040C012BEF737689F51C0D672672618C040C073F7393E5A9F51C00CE8853B17C040C0DCDAC2F3529F51C00EA14ACD1EC040C0B64B1B0E4B9F51C016342DB132C040C0C74B3789419F51C0C03DCF9F36C040C0484E266E159F51C0C171193735C040C0580053060E9F51C0A06B5F402FC040C027DD96C8059F51C07A8B87F71CC040C05D52B5DD049F51C04A99D4D006C040C054742497FF9E51C07B681F2BF8BF40C09BE61DA7E89E51C02CF52C08E5BF40C0A1BAB9F8DB9E51C061FC34EECDBF40C001A60C1CD09E51C0AF7C96E7C1BF40C057EA5910CA9E51C0CBBF9657AEBF40C0D7C1C1DEC49E51C009C21550A8BF40C07768588CBA9E51C094F947DFA4BF40C0969526A5A09E51C0DA37F7578FBF40C084BC1E4C8A9E51C0A0E238F06ABF40C04C8E3BA5839E51C0B9A6406667BF40C01EE1B4E0459E51C0691CEA7761BF40C0D5AF743E3C9E51C0F1660DDE57BF40C09D9B36E3349E51C015713AC956BF40C01157CEDE199E51C082C98D226BBF40C09148DBF8139E51C0B972F6CE68BF40C0A0FA07910C9E51C0AA0B789961BF40C027F73B14059E51C0A110018750BF40C05A626534F29D51C0A87004A914BF40C0823CBB7CEB9D51C0B401D88008BF40C0F98381E7DE9D51C0EFE2FDB8FDBE40C00CCC0A45BA9D51C01E5036E50ABF40C0952D9276A39D51C00F81238106BF40C0CD72D9E89C9D51C023D923D40CBF40C021B07268919D51C0B4588AE42BBF40C0FAB836548C9D51C0151A886533BF40C05C5A0D897B9D51C0DFC14F1C40BF40C0661536035C9D51C0D498107349BF40C0516C054D4B9D51C099D4D00660BF40C00B08AD872F9D51C0FBE6FEEA71BF40C0F6F065A2089D51C0DBFD2AC077BF40C08E3BA583F59C51C0471CB28174BF40C0B894F3C5DE9C51C0626534F279BF40C008E8BE9CD99C51C0990E9D9E77BF40C0AE7FD767CE9C51C01B7FA2B261BF40C05EBEF561BD9C51C0A0A86C5853BF40C01DCC26C0B09C51C0D89C836742BF40C0548CF337A19C51C0D9B3E73235BF40C0AC1BEF8E8C9C51C0E4DC26DC2BBF40C0B3D2A414749C51C08736001B10BF40C09B3C65355D9C51C087191A4F04BF40C04BAC8C463E9C51C044A51133FBBE40C055336B29209C51C05BCD3AE3FBBE40C0
11	La Granja	0106000020E61000000100000001030000000100000016000000C38366D7BDA851C0E7A8A3E36AC240C00473F4F8BDA851C04F3E3DB665C240C08B389D64ABA851C075E4486760C240C0709692E524A851C01381EA1F44C240C02BFC19DEACA751C063B5F97FD5C140C012A1116C5CA751C072A8DF85ADC140C008CA6DFB1EA751C090F5D4EAABC140C03271AB2006A751C0494A7A185AC340C0BB0F406A13A751C0F29881CAF8C540C0828C800A47A751C0F30016F9F5C540C0F032C34659A751C0C74CA25EF0C540C0C66B5ED559A751C0533D997FF4C540C03BA6EECA2EA751C0F1A1444B1EC740C0BE1248895DA851C00305DEC9A7C740C06D8E739B70A851C072A43330F2C640C0DF35E84B6FA851C056F31C91EFC640C070B20DDC81A851C01E1840F850C640C001158E2095A851C05853591476C540C0C63368E89FA851C026378AAC35C440C017D86322A5A851C0A1BDFA78E8C340C073F6CE68ABA851C0355F251FBBC340C0C38366D7BDA851C0E7A8A3E36AC240C0
13	La Reina	0106000020E6100000010000000103000000010000004D0000004739984D80A251C0E9B7AF03E7B640C02920ED7F80A251C0116E32AA0CB740C043E4F4F57CA251C01BD7BFEB33B740C0045ABA826DA251C0EB0088BB7AB740C00377A04E79A151C003CC7C073FB740C0DC114E0B5EA151C025404D2D5BB740C0A5F78DAF3DA151C0A2CF471971B740C00D1CD0D215A151C0D02B9E7AA4B740C04AB3791C06A151C0F8A75489B2B740C0D5E76A2BF6A051C0EEB25F77BAB740C004029D499BA051C0B3D1393FC5B740C00951BEA085A051C0401361C3D3B740C021020EA14AA051C0062B4EB516B840C06B10E6762FA051C0FB58C16F43B840C09432A9A10DA051C00F7C0C569CB840C0D8F15F2008A051C09B728577B9B840C06A34B91803A051C0DC7EF964C5B840C09F0436E7E09F51C0BF0D315EF3B840C09D4B7155D99F51C08881AE7D01B940C08236397CD29F51C03A1E335019B940C038328FFCC19F51C03046240A2DB940C08751103CBE9F51C0BA66F2CD36B940C0F20703CFBD9F51C06612F5824FB940C09015FC36C49F51C058AA0B7899B940C001892650C49F51C004392861A6B940C020240B98C09F51C02DB5DE6FB4B940C0B2666490BB9F51C06EC1525DC0B940C05B7D7555A09F51C031B2648EE5B940C084BC1E4C8A9F51C0F06AB93313BA40C00F9A5DF7569F51C0C921E2E654BA40C0E76ED74B539F51C0525F96766ABA40C09EEFA7C64B9F51C066A032FE7DBA40C070ED4449489F51C022382EE3A6BA40C0DD088B8A389F51C0CF68AB92C8BA40C00F290648349F51C0EC87D860E1BA40C06C5ED5592D9F51C091F12895F0BA40C0A9F8BF232A9F51C0696E85B01ABB40C0D5CBEF34999F51C0D8F4A0A014BB40C0179F02603CA051C0E030D12005BB40C0D0D1AA9674A051C0C64FE3DEFCBA40C02997C62FBCA051C004013274ECBA40C07A1D71C806A151C068757286E2BA40C0022A1C412AA151C06F66F4A3E1BA40C06A847EA65EA151C01C23D923D4BA40C04A287D21E4A151C02A1C412AC5BA40C038BD8BF7E3A151C0780AB952CFBA40C04D2F3196E9A151C0D2C3D0EAE4BA40C0F0F96184F0A151C005DD5ED218BB40C0EE5D83BEF4A151C0EFCA2E185CBB40C09DBCC804FCA151C0BB99D18F86BB40C05F0839EFFFA151C038A4518193BB40C0E7559DD502A251C0BA826DC493BB40C019575C1C95A251C00821205F42BB40C0B66AD784B4A251C086AA984A3FBB40C0A01B9AB2D3A251C07FBF982D59BB40C03B35971B0CA351C0745C8DEC4ABB40C08B19E1ED41A351C0556D37C137BB40C03D80457EFDA351C08D7E349C32BB40C007B309302CA451C05BD3BCE314BB40C0A7CCCD37A2A451C08CF4A276BFBA40C09D4CDC2A88A451C088B839950CBA40C01F4B1FBAA0A451C053CC41D0D1B840C0408864C8B1A451C0F965304624B840C0552E54FEB5A451C0DBDE6E490EB840C07841446ADAA451C0363B527DE7B740C04EEE77280AA551C023111AC1C6B740C008B0C8AF1FA551C0DBC2F352B1B740C0B63176C24BA551C0C139234A7BB740C0A0C552245FA551C02B31CF4A5AB740C08A22A46E67A551C0D177B7B244B740C0C233A14962A551C0BBB7223141B740C0CC5D4BC807A551C03788D68A36B740C04AF086342AA451C015C9570229B740C0FF21FDF675A351C02FA4C34318B740C07903CC7C07A351C016DA39CD02B740C0E8A38CB800A351C07A37161406B740C04739984D80A251C0E9B7AF03E7B640C0
14	Las Condes	0106000020E610000001000000010300000001000000DC000000747D1F0E12A251C0F3C98AE1EAB040C0B74604E3E0A151C055A3570394B040C0BCB20B06D7A151C0E1D4079277B040C072FC5069C4A151C09F8EC70C54B040C0D00EB8AE98A151C057B5A4A31CB040C086048C2E6FA151C04223D8B8FEAF40C0AC8E1CE90CA151C0FFAF3A72A4AF40C03DF20703CFA051C0A2EC2DE57CAF40C053EA92718CA051C06D718DCF64AF40C0F75AD07B63A051C07D23BA675DAF40C04AB20E4757A051C062DA37F757AF40C0BD8A8C0E48A051C00281CEA44DAF40C0772D211FF49F51C04EB7EC10FFAE40C03C6A4C88B99F51C01689096AF8AE40C03AB187F6B19F51C0B4C70BE9F0AE40C01553E9279C9F51C010070951BEAE40C03D1059A4899F51C0D8BB3FDEABAE40C0B28174B1699F51C0041F8315A7AE40C0139B8F6B439F51C0B83A00E2AEAE40C0A73CBA11169F51C05C02F04FA9AE40C0F2B56796049F51C007EFAB72A1AE40C09CA223B9FC9E51C03C3080F0A1AE40C0C74CA25EF09E51C093C83EC8B2AE40C073840CE4D99E51C083161230BAAE40C0831953B0C69E51C0C11E1329CDAE40C08544DAC69F9E51C092088D60E3AE40C0D7DF12807F9E51C0FD15325706AF40C0D0B7054B759E51C0DC4944F817AF40C0159161156F9E51C09E98F56228AF40C033C4B12E6E9E51C09EB5DB2E34AF40C0F38DE89E759E51C0938C9C853DAF40C06B60AB048B9E51C00F63D2DF4BAF40C0E2CAD93BA39E51C04EF04DD367AF40C0706072A3C89E51C0514B732B84AF40C0D82C978DCE9E51C09F05A1BC8FAF40C07F15E0BBCD9E51C0FB9463B2B8AF40C08F1B7E37DD9E51C09D685721E5AF40C0C30E63D2DF9E51C0A4E4D53906B040C03D635FB2F19E51C02FE1D05B3CB040C0EE43DE72F59E51C090DC9A745BB040C000FDBE7FF39E51C09775FF5888B040C077103B53E89E51C05F0CE544BBB040C04FAE2990D99E51C0DE718A8EE4B040C022A98592C99E51C075AE282504B140C0A297512CB79E51C052465C001AB140C0D5EB1681B19E51C0FD6CE4BA29B140C082AB3C81B09E51C010AE80423DB140C0ADF71BEDB89E51C0DBC35E2860B140C0C405A051BA9E51C032AD4D637BB140C0C1FEEBDCB49E51C0FFAF3A72A4B140C0842D76FBAC9E51C0DE0033DFC1B140C0CC41D0D1AA9E51C0C2BD326FD5B140C01AA88C7F9F9E51C0F29881CAF8B140C0D6E253008C9E51C054C8957A16B240C07EFFE6C5899E51C08369183E22B240C004CB1132909E51C0D0807A336AB240C0D2730B5D899E51C04B2366F679B240C044DB3175579E51C077A38FF980B240C0448A01124D9E51C0AE9D280989B240C02907B309309E51C0C5C551B989B240C0959A3DD00A9E51C00F4240BE84B240C0A646E867EA9D51C02C103D2993B240C0BC783F6EBF9D51C0670E492D94B240C0446FF1F09E9D51C0CFC0C8CB9AB240C053EA92718C9D51C0ED2AA4FCA4B240C0035DFB027A9D51C0F03499F1B6B240C0AE2CD159669D51C0E4A3C519C3B240C0D74B5304389D51C028D192C7D3B240C0861F9C4F1D9D51C09F01F566D4B240C0CB129D65169D51C06688635DDCB240C0B56CAD2F129D51C0F1B8A81611B340C051BEA085049D51C0EC866D8B32B340C0BC5AEECC049D51C0C37E4FAC53B340C082AAD1AB019D51C0C58EC6A17EB340C0759483D9049D51C0840CE4D9E5B340C08449F1F1099D51C02E56D4601AB440C030D5CC5A0A9D51C06E85B01A4BB440C0EC2FBB270F9D51C0705B5B785EB440C0D925AAB7069D51C08FA50F5D50B540C0841266DAFE9C51C0498446B071B540C0FC56EBC4E59C51C0E4839ECDAAB540C0DE1D19ABCD9C51C06C425A63D0B540C05AB741EDB79C51C0FD12F1D6F9B540C0AD4F39268B9C51C0B2F336363BB640C04580D3BB789C51C08F8B6A1151B640C0C2FC1532579C51C05BECF65965B640C0FB761211FE9B51C02D78D15790B640C0A646E867EA9B51C021E7FD7F9CB640C0095053CBD69B51C0F46C567DAEB640C01D3A3DEFC69B51C0FEF2C98AE1B640C085E97B0DC19B51C06C3D433866B740C02C7E5358A99B51C05F268A90BAB740C07F501729949B51C0A46FD23428B840C0AEA06989959B51C0CCD4247843B840C01ADCD6169E9B51C02FA699EE75B840C00F99F221A89B51C049861C5BCFB840C0C2FBAA5CA89B51C0166C239EECB840C0390F27309D9B51C0B3075A8121B940C0E529ABE97A9B51C09FAEEE586CB940C09016670C739B51C0588D25AC8DB940C0BB5F05F86E9B51C07D7901F6D1B940C022C495B3779B51C0CE1951DA1BBA40C0F92D3A596A9B51C07FF6234564BA40C06C3D4338669B51C09AD024B1A4BA40C0C3B81B446B9B51C09487855AD3BA40C00D5531957E9B51C0F67B629D2ABB40C0FEF33460909B51C0C34A051555BB40C0D2E1218C9F9B51C083143C855CBB40C07768588CBA9B51C0DF52CE177BBB40C0F9156BB8C89B51C0B35DA10F96BB40C0E272BC02D19B51C0153C855CA9BB40C03B8DB454DE9B51C09ACC785BE9BB40C07DCA3159DC9B51C0C7D79E5912BC40C0B6BB07E8BE9B51C08A592F8672BC40C0287D21E4BC9B51C0DCD6169E97BC40C03596B036C69B51C0E67805A227BD40C06500A8E2C69B51C0FD9FC37C79BD40C06F46CD57C99B51C0C6DFF60489BD40C06F63B323D59B51C08B4F01309EBD40C0C45F9335EA9B51C0BF45274BADBD40C0FE63213A049C51C038D73043E3BD40C00BB43BA4189C51C011AB3FC230BE40C02E3C2F151B9C51C0F888981249BE40C0A20DC006449C51C045D5AF743EBE40C0E20511A9699C51C033FCA71B28BE40C0C6DFF604899C51C0008BFCFA21BE40C0B1DB6795999C51C03CA06CCA15BE40C068075C57CC9C51C0A33CF372D8BD40C044882B67EF9C51C085E97B0DC1BD40C019E42EC2149D51C08AADA06989BD40C0C5758C2B2E9D51C0A56B26DF6CBD40C0378B170B439D51C09241EE224CBD40C0A986FD9E589D51C0D55E44DB31BD40C02B6B9BE2719D51C02C9ACE4E06BD40C0ED9FA701839D51C0A3906456EFBC40C094D920938C9D51C077DCF0BBE9BC40C075AF93FAB29D51C032005471E3BC40C067B96C74CE9D51C0AE9CBD33DABC40C0522635B4019E51C0AA471ADCD6BC40C0DF8AC404359E51C007B47405DBBC40C0E90AB6114F9E51C0E4D70FB1C1BC40C036C82423679E51C079CA6ABA9EBC40C0ABB019E0829E51C03C6BB75D68BC40C0DA37F7578F9E51C0F27A30293EBC40C0828E56B5A49E51C09566F3380CBC40C0548B8862F29E51C08C497F2F85BB40C066F9BA0CFF9E51C0130F289B72BB40C00CE8853B179F51C016F6B4C35FBB40C08FFD2C96229F51C0ABD1AB014ABB40C0C7116BF1299F51C06536C82423BB40C049D6E1E82A9F51C00DFCA886FDBA40C06C5ED5592D9F51C091F12895F0BA40C00F290648349F51C0EC87D860E1BA40C0DD088B8A389F51C0CF68AB92C8BA40C070ED4449489F51C022382EE3A6BA40C09EEFA7C64B9F51C066A032FE7DBA40C0E76ED74B539F51C0525F96766ABA40C00F9A5DF7569F51C0C921E2E654BA40C084BC1E4C8A9F51C0F06AB93313BA40C05B7D7555A09F51C031B2648EE5B940C0B2666490BB9F51C06EC1525DC0B940C020240B98C09F51C02DB5DE6FB4B940C001892650C49F51C004392861A6B940C09015FC36C49F51C058AA0B7899B940C08194D8B5BD9F51C09679ABAE43B940C08751103CBE9F51C0BA66F2CD36B940C038328FFCC19F51C03046240A2DB940C08236397CD29F51C03A1E335019B940C09D4B7155D99F51C08881AE7D01B940C09F0436E7E09F51C0BF0D315EF3B840C06A34B91803A051C0DC7EF964C5B840C0D8F15F2008A051C09B728577B9B840C09432A9A10DA051C00F7C0C569CB840C06B10E6762FA051C0FB58C16F43B840C021020EA14AA051C0062B4EB516B840C00951BEA085A051C0401361C3D3B740C004029D499BA051C0B3D1393FC5B740C0D5E76A2BF6A051C0EEB25F77BAB740C04AB3791C06A151C0F8A75489B2B740C00D1CD0D215A151C0D02B9E7AA4B740C0A5F78DAF3DA151C0A2CF471971B740C0DC114E0B5EA151C025404D2D5BB740C00377A04E79A151C003CC7C073FB740C0045ABA826DA251C0EB0088BB7AB740C043E4F4F57CA251C01BD7BFEB33B740C02920ED7F80A251C0116E32AA0CB740C04739984D80A251C0E9B7AF03E7B640C0E8A38CB800A351C07A37161406B740C07903CC7C07A351C016DA39CD02B740C0FF21FDF675A351C02FA4C34318B740C04AF086342AA451C015C9570229B740C0CC5D4BC807A551C03788D68A36B740C0C233A14962A551C0BBB7223141B740C0CB11329067A551C0D177B7B244B740C07C0F971C77A551C054FF209221B740C00B410E4A98A551C04E7D2079E7B640C07E37DDB243A651C0780DFAD2DBB540C0790261A758A651C001A3CB9BC3B540C0A5BC564277A651C09B012EC896B540C028D2FD9C82A651C04B3D0B4279B540C06F675F7990A651C0E09D7C7A6CB540C0ECF99AE5B2A651C0B0C8AF1F62B540C0C5C72764E7A651C0710168942EB540C0EE06D15AD1A651C08C4CC0AF91B440C029E8F692C6A651C0747CB43863B440C026FBE769C0A651C086E7A56263B440C0D0251C7A8BA651C01DC70F9546B440C04A7EC4AF58A651C056D80C7041B440C0C7BAB88D06A651C0700B96EA02B440C02A5778978BA551C04D874ECFBBB340C02EC901BB9AA451C0A08CF161F6B240C0BA84436FF1A351C0F3AD0FEB8DB240C01E3526C45CA351C0583A1F9E25B240C071C79BFC16A351C0FDF50A0BEEB140C0800EF3E505A351C0E3C3EC65DBB140C0ACAC6D8AC7A251C0EE9579ABAEB140C04AB54FC763A251C02387889B53B140C0588E90813CA251C09082A7902BB140C0CCB4FD2B2BA251C03DD7F7E120B140C0747D1F0E12A251C0F3C98AE1EAB040C0
15	Lo Barnechea	0106000020E61000000100000001030000000100000095030000F4FDD478E98D51C0EBFD463B6E9C40C04BADF71BED8D51C08F5033A48A9C40C03ACAC16C028E51C0350BB43BA49C40C012A5BDC1178E51C0A9BC1DE1B49C40C0C6A69542208E51C029965B5A0D9D40C0D8B628B3418E51C03737A6272C9D40C0A4E029E44A8E51C0BCB0355B799D40C0D5CC5A0A488E51C0998235CEA69D40C03BA92F4B3B8E51C0EF2076A6D09D40C083A3E4D5398E51C0B8020AF5F49D40C0132D793C2D8E51C0096F0F42409E40C0609335EA218E51C0C24D4695619E40C057B26323108E51C09CC420B0729E40C0B1E07EC0038E51C0F819170E849E40C014EAE923F08D51C0739F1C05889E40C03B6D8D08C68D51C07D09151C5E9E40C03DB83B6BB78D51C027C286A7579E40C054E0641BB88D51C06211C30E639E40C0C45C52B5DD8D51C06DFFCA4A939E40C06E4C4F58E28D51C0A67EDE54A49E40C02BBEA1F0D98D51C05AF10D85CF9E40C0FFCF61BEBC8D51C014CFD902429F40C02D98F8A3A88D51C0734BAB21719F40C01AA88C7F9F8D51C0359A5C8C819F40C02A711DE38A8D51C010AD156D8E9F40C0E1D40792778D51C0E4326E6AA09F40C0B4E908E0668D51C023C0E95DBC9F40C0828FC18A538D51C0DA8D3EE603A040C0562C7E53588D51C0AA2C0ABB28A040C0F8A8BF5E618D51C07863416150A040C02C9FE579708D51C0F1BA7EC16EA040C0FED30D14788D51C0C1525DC0CBA040C0C9ACDEE1768D51C07B82C476F7A040C04F78094E7D8D51C0AE2D3C2F15A140C03F8F519E798D51C0573D601E32A140C05A9E0777678D51C055DB4DF04DA140C0850838842A8D51C04FAF946588A140C012BF620D178D51C097C9703C9FA140C02C802903078D51C0A33CF372D8A140C0E6EAC726F98C51C05E83BEF4F6A140C0AE8218E8DA8C51C034643C4A25A240C06D904946CE8C51C080F0A1444BA240C00D37E0F3C38C51C0BB7F2C4487A240C06FF25B74B28C51C0567F8461C0A240C02F51BD35B08C51C07102D369DDA240C0A01518B2BA8C51C06FBDA60705A340C03CBEBD6BD08C51C0AFB14B546FA340C0992A1895D48C51C0CD5B751DAAA340C08A3E1F65C48C51C07DE71725E8A340C0E068C70DBF8C51C079AEEFC341A440C0287D21E4BC8C51C078B988EFC4A440C0917D9065C18C51C0E544BB0A29A540C0D670917BBA8C51C02F698CD651A540C0EB71DF6A9D8C51C030629F008AA540C05E64027E8D8C51C0F8C43A55BEA540C0569DD5027B8C51C049DA8D3EE6A540C05055A181588C51C02123A0C211A640C0C79C67EC4B8C51C0D3DC0A6135A640C091B6F1272A8C51C0E8BE9CD9AEA640C0E49F19C4078C51C030BB270F0BA740C0D2E3F736FD8B51C0492D944C4EA740C0A376BF0AF08B51C038876BB587A740C0B936548CF38B51C06C938AC6DAA740C03F19E3C3EC8B51C072A774B0FEA740C004C765DCD48B51C01406651A4DA840C0567F8461C08B51C07BBDFBE3BDA840C0FFCC203EB08B51C05187156EF9A840C037DE1D19AB8B51C0B9A7AB3B16A940C0450E1137A78B51C0711E4E603AA940C00305DEC9A78B51C0EA4141295AA940C022895E46B18B51C063416150A6A940C0520DFB3DB18B51C0079ACFB9DBA940C0B2632310AF8B51C0884A2366F6A940C0B2463D44A38B51C05166834C32AA40C055DAE21A9F8B51C0C381902C60AA40C0265646239F8B51C00EF7915B93AA40C05BB4006DAB8B51C0B87361A417AB40C0FE47A643A78B51C02A8F6E8445AB40C03605323B8B8B51C09AB0FD648CAB40C0B727486C778B51C065C6DB4AAFAB40C05DBF60376C8B51C0F241CF66D5AB40C0D80DDB16658B51C08CBCAC8905AC40C04AB20E47578B51C0AD307DAF21AC40C0DE736039428B51C0E700C11C3DAC40C06D1ADB6B418B51C073F7393E5AAC40C0658D7A88468B51C0BF9A030473AC40C04C1AA375548B51C00EDAAB8F87AC40C08200193A768B51C06C054D4BACAC40C0DE21C500898B51C0F110C64FE3AC40C0C30C8D27828B51C090F7AA9509AD40C041F4A44C6A8B51C09983A0A355AD40C0DEC7D11C598B51C0CFA0A17F82AD40C0CD76853E588B51C006D50627A2AD40C0F52C08E57D8B51C050E27327D8AD40C04031B2648E8B51C0A4FB3905F9AD40C01D925A28998B51C0FA7C941117AE40C09EEE3CF19C8B51C0C020E9D32AAE40C0B4C876BE9F8B51C01AFD683865AE40C0F73C7FDAA88B51C05C7171546EAE40C02C8194D8B58B51C019E6046D72AE40C0C939B187F68B51C0F1D7648D7AAE40C0A4552DE9288C51C06CD102B4ADAE40C02EC72B103D8C51C0C9C859D8D3AE40C0F9D687F5468C51C0F261F6B2EDAE40C0F163CC5D4B8C51C0F9C08EFF02AF40C00E2F88484D8C51C01D39D21918AF40C0336DFFCA4A8C51C083DA6FED44AF40C0A3923A014D8C51C0070ABC934FAF40C006BCCCB0518C51C06D205D6C5AAF40C04AB54FC7638C51C08A73D4D171AF40C01B9C887E6D8C51C0C76471FF91AF40C0734BAB21718C51C00726378AACAF40C0F052EA92718C51C0D40B3ECDC9AF40C0CDE49B6D6E8C51C0C89750C1E1AF40C05EBC1FB75F8C51C068E6C93505B040C0D65416855D8C51C0033E3F8C10B040C02F8672A25D8C51C0A04E797423B040C0691CEA77618C51C0C03DCF9F36B040C0E7A8A3E36A8C51C03F0114234BB040C0FACF9A1F7F8C51C0FDFA213658B040C0BFD4CF9B8A8C51C0C0B167CF65B040C06CCEC133A18C51C046088F368EB040C0D8D5E429AB8C51C02829B000A6B040C027124C35B38C51C015C440D7BEB040C054E0641BB88C51C08509A359D9B040C0BDC62E51BD8C51C0198C118942B140C06F490ED8D58C51C0C45A7C0A80B140C0645A9BC6F68C51C0BD8BF7E3F6B140C0153B1A87FA8C51C05EF1D4230DB240C0B24813EF008D51C0A9DBD9571EB240C089EC832C0B8D51C02BA391CF2BB240C0F25D4A5D328D51C0419DF2E846B240C09C6A2DCC428D51C02DB308C556B240C04B1DE4F5608D51C0D847A7AE7CB240C02A37514B738D51C0A1BB24CE8AB240C09AB33EE5988D51C03F00A94D9CB240C022382EE3A68D51C0D33252EFA9B240C090831266DA8D51C0FE9AAC510FB340C01AC1C6F5EF8D51C05E9CF86A47B340C017D7F84CF68D51C08A73D4D171B340C041B8020AF58D51C04301DBC188B340C073A1F2AFE58D51C0603DEE5BADB340C039F1D58EE28D51C007600322C4B340C092088D60E38D51C08318E8DA17B440C027A3CA30EE8D51C08D5DA27A6BB440C017F19D98F58D51C0923D42CD90B440C0999EB0C4038E51C089247A19C5B440C0369204E10A8E51C06403E962D3B440C02A6F47382D8E51C041D5E8D500B540C044C18C29588E51C01B9DF3531CB540C0062AE3DF678E51C0892991442FB540C040F7E5CC768E51C07C8159A148B540C095D6DF12808E51C003232F6B62B540C040852348A58E51C0649291B3B0B540C090696D1ADB8E51C038C0CC77F0B540C01990BDDEFD8E51C046CF2D7425B640C0E8F7FD9B178F51C02503401537B640C06806F1811D8F51C084F4143944B640C06DA983BC1E8F51C01F69705B5BB640C0D4F02DAC1B8F51C07F130A1170B640C09D2D20B41E8F51C0DDED7A698AB640C05CC98E8D408F51C040506EDBF7B640C0041DAD6A498F51C0E90E62670AB740C0E8A221E3518F51C05516855D14B740C06D8E739B708F51C03A07CF8426B740C0B01C2103798F51C087FBC8AD49B740C024B4E55C8A8F51C0A2B2614D65B740C0139A2496948F51C0A10F96B1A1B740C0969526A5A08F51C0D53F8864C8B740C0C4E8B985AE8F51C0F6622827DAB740C0817A336ABE8F51C0BF0AF0DDE6B740C0D6FECEF6E88F51C07A008BFCFAB740C09A0645F3009051C0E4D9E55B1FB840C06937FA980F9051C03D0E83F92BB840C0D00CE2033B9051C0613596B036B840C025068195439051C07B4ACE893DB840C0D8D30E7F4D9051C0B54E5C8E57B840C004543882549051C058569A9482B840C024F25D4A5D9051C0548CF337A1B840C0554FE61F7D9051C0A439B2F2CBB840C08C69A67B9D9051C0B325AB22DCB840C019390B7BDA9051C017B7D100DEB840C055302AA9139151C0BDC282FB01B940C0959F54FB749151C0FB03E5B67DB940C03201BF46929151C0AF5FB01BB6B940C0ADDA3521AD9151C0A0A696ADF5B940C0FFE9060ABC9151C0FB93F8DC09BA40C00F812381069251C0516C054D4BBA40C0D7DAFB54159251C05FD3838252BA40C0D0B87020249251C0EBAD81AD12BA40C0E0F25833329251C076DF313CF6B940C0C617EDF1429251C042E90B21E7B940C0CD902A8A579251C03A3FC571E0B940C0CE52B29C849251C049BDA772DAB940C0ED444948A49251C008944DB9C2B940C0210725CCB49251C0ED7E15E0BBB940C0865AD3BCE39251C024456458C5B940C0CEC5DFF6049351C09B92ACC3D1B940C02FA4C343189351C036EA211ADDB940C030F5F3A6229351C0823CBB7CEBB940C08C2D0439289351C09566F3380CBA40C0978DCEF9299351C089CE328B50BA40C0A73FFB91229351C0B03907CF84BA40C0A5BDC117269351C0983446EBA8BA40C0C765DCD4409351C0D9226937FABA40C036E84B6F7F9351C005F9D9C875BB40C004FF5BC98E9351C0C87BD5CA84BB40C0A83462669F9351C004FF5BC98EBB40C06B0BCF4BC59351C09831056B9CBB40C057276728EE9351C0378DEDB5A0BB40C02CF180B2299451C0A83AE466B8BB40C0317DAF21389451C0A2B77878CFBB40C0A7B393C1519451C00F9BC8CC05BC40C0D3872EA86F9451C02992AF0452BC40C02502D53F889451C09203763579BC40C0B1A71DFE9A9451C057EE056685BC40C06B28B517D19451C093718C648FBC40C01A8A3BDEE49451C02A745E6397BC40C0AB3DEC85029551C093FC885FB1BC40C05DC30C8D279551C098BF42E6CABC40C0A818E76F429551C0588FFB56EBBC40C07D23BA675D9551C02C7DE882FABC40C04DBC033C699551C0E030D12005BD40C0724EECA17D9551C06F6589CE32BD40C09357E718909551C0A30392B06FBD40C0A0A70183A49551C00F62670A9DBD40C055682096CD9551C0DF162CD505BE40C07B681F2BF89551C087C43D963EBE40C0C7BDF90D139651C0D2393FC571BE40C00D7041B62C9651C0A795422097BE40C069FCC22B499651C049809A5AB6BE40C086014BAE629651C00B9B012EC8BE40C0AA0EB9196E9651C0707D586FD4BE40C007B29E5A7D9651C0AAB5300BEDBE40C06DC5FEB27B9651C08C118942CBBE40C0D55DD905839651C0E867EA758BBE40C07E1CCD91959651C0E17D552E54BE40C09817601F9D9651C00AF4893C49BE40C04C33DDEBA49651C08AE5965643BE40C0C39D0B23BD9651C0810706103EBE40C087A5811FD59651C0FDC0559E40BE40C0A60F5D50DF9651C0EE76BD3445BE40C01F645930F19651C0AAD4EC8156BE40C0433D7D04FE9651C0DD4598A25CBE40C00A4CA7751B9751C02B172AFF5ABE40C0C5008926509751C0F7C9518028BE40C0394371C79B9751C0B8CEBF5DF6BD40C0A7069ACFB99751C08978EBFCDBBD40C04E7ADFF8DA9751C001C0B167CFBD40C092B06F27119851C07BF486FBC8BD40C05AD93EE42D9851C0E7FBA9F1D2BD40C0DCD78173469851C07520EBA9D5BD40C0E7C8CA2F839851C0F0879FFF1EBE40C01F85EB51B89851C00AA359D93EBE40C0D2890453CD9851C09C50888043BE40C0008FA850DD9851C02C62D8614CBE40C0C4995FCD019951C0D7DF12807FBE40C081B3942C279951C085CFD6C1C1BE40C09FE925C6329951C02BA1BB24CEBE40C03CF71E2E399951C044FD2E6CCDBE40C0E2CB4411529951C071AB2006BABE40C011397D3D5F9951C062105839B4BE40C0B8921D1B819951C041D653ABAFBE40C0B22FD978B09951C0912C6002B7BE40C0AA44D95BCA9951C0F73C7FDAA8BE40C000A94D9CDC9951C034BA83D899BE40C0672AC423F19951C00EBDC5C37BBE40C07B9FAA42039A51C0D50968226CBE40C00B7DB08C0D9A51C0FA2AF9D85DBE40C0FEF15EB5329A51C08B19E1ED41BE40C07FDC7EF9649A51C020D26F5F07BE40C001DBC1887D9A51C06B990CC7F3BD40C0997FF44D9A9A51C093399677D5BD40C011A96917D39A51C0D07CCEDDAEBD40C049D74CBED99A51C0A1F831E6AEBD40C0E831CA332F9B51C05DF8C1F9D4BD40C097ADF545429B51C0CE88D2DEE0BD40C09F91088D609B51C03811FDDAFABD40C09FAEEE586C9B51C072A774B0FEBD40C0C9923996779B51C06B65C22FF5BD40C014AE47E17A9B51C01C430070ECBD40C0E0BA6246789B51C00BB5A679C7BD40C092E9D0E9799B51C048FE60E0B9BD40C03CBF28417F9B51C0A6811FD5B0BD40C03E78EDD2869B51C097E65608ABBD40C0AF0B3F389F9B51C0B4CBB73EACBD40C0FC36C478CD9B51C0B62DCA6C90BD40C06F46CD57C99B51C0C6DFF60489BD40C06500A8E2C69B51C0FD9FC37C79BD40C03596B036C69B51C0E67805A227BD40C0287D21E4BC9B51C0DCD6169E97BC40C0B6BB07E8BE9B51C08A592F8672BC40C07DCA3159DC9B51C0C7D79E5912BC40C03B8DB454DE9B51C09ACC785BE9BB40C0E272BC02D19B51C0153C855CA9BB40C0F9156BB8C89B51C0B35DA10F96BB40C07768588CBA9B51C0DF52CE177BBB40C0D2E1218C9F9B51C083143C855CBB40C0FEF33460909B51C0C34A051555BB40C00D5531957E9B51C0F67B629D2ABB40C0C3B81B446B9B51C09487855AD3BA40C06C3D4338669B51C09AD024B1A4BA40C0F92D3A596A9B51C07FF6234564BA40C022C495B3779B51C0CE1951DA1BBA40C0BB5F05F86E9B51C07D7901F6D1B940C09016670C739B51C0588D25AC8DB940C0E529ABE97A9B51C09FAEEE586CB940C0390F27309D9B51C0B3075A8121B940C0C2FBAA5CA89B51C0166C239EECB840C00F99F221A89B51C049861C5BCFB840C01ADCD6169E9B51C02FA699EE75B840C0AEA06989959B51C0CCD4247843B840C07F501729949B51C0A46FD23428B840C02C7E5358A99B51C05F268A90BAB740C085E97B0DC19B51C06C3D433866B740C01D3A3DEFC69B51C0FEF2C98AE1B640C0095053CBD69B51C0F46C567DAEB640C0BD378600E09B51C088653387A4B640C0FB761211FE9B51C02D78D15790B640C0C2FC1532579C51C05BECF65965B640C04580D3BB789C51C08F8B6A1151B640C0AD4F39268B9C51C0B2F336363BB640C05AB741EDB79C51C0FD12F1D6F9B540C0DE1D19ABCD9C51C06C425A63D0B540C0FC56EBC4E59C51C0E4839ECDAAB540C0841266DAFE9C51C0498446B071B540C0D925AAB7069D51C08FA50F5D50B540C0EC2FBB270F9D51C0705B5B785EB440C030D5CC5A0A9D51C06E85B01A4BB440C08449F1F1099D51C02E56D4601AB440C0759483D9049D51C0840CE4D9E5B340C082AAD1AB019D51C0C58EC6A17EB340C0BC5AEECC049D51C0C37E4FAC53B340C051BEA085049D51C0EC866D8B32B340C0B56CAD2F129D51C0F1B8A81611B340C0CB129D65169D51C06688635DDCB240C0861F9C4F1D9D51C09F01F566D4B240C0D74B5304389D51C028D192C7D3B240C0AE2CD159669D51C0E4A3C519C3B240C0035DFB027A9D51C0F03499F1B6B240C053EA92718C9D51C0ED2AA4FCA4B240C0446FF1F09E9D51C0CFC0C8CB9AB240C0BC783F6EBF9D51C0670E492D94B240C0A646E867EA9D51C02C103D2993B240C0959A3DD00A9E51C00F4240BE84B240C02907B309309E51C0C5C551B989B240C0448A01124D9E51C0AE9D280989B240C044DB3175579E51C077A38FF980B240C0D2730B5D899E51C04B2366F679B240C004CB1132909E51C0D0807A336AB240C07EFFE6C5899E51C08369183E22B240C0D6E253008C9E51C054C8957A16B240C01AA88C7F9F9E51C0F29881CAF8B140C0CC41D0D1AA9E51C0C2BD326FD5B140C0842D76FBAC9E51C0DE0033DFC1B140C0C1FEEBDCB49E51C0FFAF3A72A4B140C0C405A051BA9E51C032AD4D637BB140C0ADF71BEDB89E51C0DBC35E2860B140C082AB3C81B09E51C010AE80423DB140C0D5EB1681B19E51C0FD6CE4BA29B140C0A297512CB79E51C052465C001AB140C022A98592C99E51C075AE282504B140C04FAE2990D99E51C0DE718A8EE4B040C077103B53E89E51C05F0CE544BBB040C000FDBE7FF39E51C09775FF5888B040C0EE43DE72F59E51C090DC9A745BB040C03D635FB2F19E51C02FE1D05B3CB040C0C30E63D2DF9E51C0A4E4D53906B040C08F1B7E37DD9E51C09D685721E5AF40C07F15E0BBCD9E51C0FB9463B2B8AF40C0D82C978DCE9E51C09F05A1BC8FAF40C0706072A3C89E51C0514B732B84AF40C0E2CAD93BA39E51C04EF04DD367AF40C06B60AB048B9E51C00F63D2DF4BAF40C0F38DE89E759E51C0938C9C853DAF40C033C4B12E6E9E51C09EB5DB2E34AF40C0159161156F9E51C09E98F56228AF40C0D7DF12807F9E51C0FD15325706AF40C08544DAC69F9E51C092088D60E3AE40C0831953B0C69E51C0C11E1329CDAE40C073840CE4D99E51C083161230BAAE40C0C74CA25EF09E51C093C83EC8B2AE40C09CA223B9FC9E51C03C3080F0A1AE40C0F2B56796049F51C007EFAB72A1AE40C0A73CBA11169F51C05C02F04FA9AE40C0139B8F6B439F51C0B83A00E2AEAE40C085B01A4B589F51C0800C1D3BA8AE40C0CC7C073F719F51C022382EE3A6AE40C03D1059A4899F51C0D8BB3FDEABAE40C0350873BB979F51C0A7203F1BB9AE40C073D9E89C9F9F51C0EF1D3526C4AE40C03AB187F6B19F51C0B4C70BE9F0AE40C03C6A4C88B99F51C01689096AF8AE40C0772D211FF49F51C04EB7EC10FFAE40C0BD8A8C0E48A051C00281CEA44DAF40C04AB20E4757A051C062DA37F757AF40C0F75AD07B63A051C07D23BA675DAF40C053EA92718CA051C06D718DCF64AF40C03DF20703CFA051C0A2EC2DE57CAF40C0632992AF04A151C00E2E1D739EAF40C060C77F8120A151C0F18288D4B4AF40C0D6C6D8092FA151C0193A765089AF40C01B0E4B033FA151C0A14ACD1E68AF40C074999A046FA151C0AF43352559AF40C0EC8502B683A151C0ECC039234AAF40C041B62C5F97A151C05C001AA54BAF40C06D59BE2EC3A151C0C233A14962AF40C0FC8D76DCF0A151C056664AEB6FAF40C0F96871C630A251C0A0E238F06AAF40C0795C548B88A251C00A3197546DAF40C040683D7C99A251C0DEE4B7E864AF40C0954737C2A2A251C0B821C66B5EAF40C0D0D6C1C1DEA251C00C3D62F4DCAE40C03541D47D00A351C0C93D5DDDB1AE40C07619FED30DA351C0C0594A9693AE40C0569BFF571DA351C027A5A0DB4BAE40C030293E3E21A351C0651C23D923AE40C007B64AB038A351C09CA223B9FCAD40C04089CF9D60A351C062D8614CFAAD40C0B75ED38382A351C0CD3D247CEFAD40C0A24621C9ACA351C0C18F6AD8EFAD40C0B9162D40DBA351C0626A4B1DE4AD40C01CD13DEB1AA451C09B75C6F7C5AD40C0E1EF17B325A451C0DC476E4DBAAD40C07104A9143BA451C0699082A790AD40C0295E656D53A451C095D6DF1280AD40C0895C70067FA451C0FC54151A88AD40C04FCC7A3194A451C0390CE6AF90AD40C03ECC5EB69DA451C086A92D7590AD40C002B7EEE6A9A451C0C5ABAC6D8AAD40C03997E2AAB2A451C0D0D4EB1681AD40C00BD28C45D3A451C010919A7631AD40C046072461DFA451C00C1F115322AD40C06D1B4641F0A451C043AB933314AD40C0BBEF181EFBA451C04B04AA7F10AD40C09031772D21A551C0B82231410DAD40C08C3045B934A551C0E013EB54F9AC40C0A7B393C151A551C02D431CEBE2AC40C006A1BC8FA3A551C04B1DE4F560AC40C047938B31B0A551C0492A53CC41AC40C01D3A3DEFC6A551C0682101A3CBAB40C04AEEB089CCA551C00820B58993AB40C08350DEC7D1A551C07F164B917CAB40C01A53B0C6D9A551C0F33CB83B6BAB40C059C345EEE9A551C0857CD0B359AB40C08597E0D407A651C0D481ACA756AB40C04982700514A651C012842BA050AB40C00A80F10C1AA651C0BEA4315A47AB40C0F817416326A651C047E9D2BF24AB40C00514EAE923A651C01CD13DEB1AAB40C0B55208E412A651C040BE840A0EAB40C038143E5B07A651C07CB60E0EF6AA40C0F31DFCC401A651C0D9E89C9FE2AA40C0C6353E93FDA551C07D259012BBAA40C0DA59F44E05A651C02D3E05C078AA40C09FAF592E1BA651C08445459C4EAA40C05951836918A651C045B8C9A832AA40C079573D601EA651C04F3FA88B14AA40C0C6C37B0E2CA651C09E0AB8E7F9A940C0DA01D71533A651C0F30016F9F5A940C0DD088B8A38A651C09964E42CECA940C0F27A30293EA651C03161342BDBA940C00B42791F47A651C0BF45274BADA940C0C8ED974F56A651C0931D1B8178A940C06A6AD95A5FA651C0B2F677B647A940C0BADA8AFD65A651C09A6038D730A940C047CB811E6AA651C04243FF0417A940C0FE9C82FC6CA651C09AB2D30FEAA840C0F4A44C6A68A651C0309FAC18AEA840C0B14D2A1A6BA651C09775FF5888A840C08FFF024180A651C0DFE1766858A840C0DE3B6A4C88A651C02BA391CF2BA840C09274CDE49BA651C04DD7135D17A840C007EFAB72A1A651C055DFF94509A840C0BC3E73D6A7A651C0F0A5F0A0D9A740C0438CD7BCAAA651C0145FED28CEA740C088687407B1A651C0484F9143C4A740C0FB777DE6ACA651C0E78D93C2BCA740C0AC6F6072A3A651C08FDE701FB9A740C042EA76F695A651C0088ECBB8A9A740C0068195438BA651C073D6A71C93A740C017670C7382A651C0A0FF1EBC76A740C0B3EC496073A651C057B1F84D61A740C0E92ADD5D67A651C08FC2F5285CA740C03620425C39A651C0D591239D81A740C0AC1919E42EA651C02E7590D783A740C0A46FD23428A651C0389ECF807AA740C0734C16F71FA651C0CA52EBFD46A740C017F4DE1802A651C01B4CC3F011A740C0122EE411DCA551C094C151F2EAA640C015E46723D7A551C081053065E0A640C09A780778D2A551C0DF6B088ECBA640C064E94317D4A551C0C51C041DADA640C082531F48DEA551C00249D8B793A640C0A9674128EFA551C022E17B7F83A640C03C1570CFF3A551C0E7C589AF76A640C011346612F5A551C0BAC0E5B166A640C0D88349F1F1A551C0BAD7497D59A640C01DAB949EE9A551C0B63176C24BA640C0D829560DC2A551C0CDE506431DA640C0A54A94BDA5A551C06E35EB8CEFA540C0168733BF9AA551C0C72FBC92E4A540C07F30F0DC7BA551C0205ED72FD8A540C006103E9468A551C0A56ABB09BEA540C0327381CB63A551C0240B98C0ADA540C0223999B855A551C09C69C2F693A540C0E0F2583332A551C0F629C76471A540C03E22A64412A551C0BDC799266CA540C05A9C31CC09A551C03830B95164A540C093567C43E1A451C08F37F92D3AA540C06C5CFFAECFA451C0247B849A21A540C06077BAF3C4A451C02F87DD770CA540C0EAAEEC82C1A451C0419B1C3EE9A440C0B3B794F3C5A451C08B8C0E48C2A440C06C3F19E3C3A451C00CC9C9C4ADA440C08DF161F6B2A451C0C710001C7BA440C01286014BAEA451C037E2C96E66A440C0FA43334FAEA451C0FB58C16F43A440C0EA40D653ABA451C07C61325530A440C014EB54F99EA451C0663387A416A440C013807F4A95A451C003D0285DFAA340C0AFEB17EC86A451C0630D17B9A7A340C0FC6EBA6587A451C0967840D994A340C080D250A390A451C03145B9347EA340C0F566D47C95A451C01747E5266AA340C0EB8EC536A9A451C08AE8D7D64FA340C0C79E3D97A9A451C09D9E776341A340C0F6B704E09FA451C0C993A46B26A340C08DD13AAA9AA451C0397CD28904A340C0FDF675E09CA451C0AED689CBF1A240C03C670B08ADA451C07EE4D6A4DBA240C0D505BCCCB0A451C0B43C0FEECEA240C05FEFFE78AFA451C0098B8A389DA240C0F8A75489B2A451C0EF586C938AA240C06EBE11DDB3A451C027F6D03E56A240C01E51A1BAB9A451C0D53E1D8F19A240C06E8AC745B5A451C0C669882AFCA140C0F304C24EB1A451C045D61A4AEDA140C06CE8667FA0A451C08BE07F2BD9A140C06728EE7893A451C096CFF23CB8A140C00070ECD973A451C0459DB98784A140C03B00E2AE5EA451C0D13DEB1A2DA140C0A54E401361A451C044300E2E1DA140C0603E59315CA451C0A52C431CEBA040C0F450DB8651A451C06AC020E9D3A040C0D0F23CB83BA451C0425BCEA5B8A040C036035C902DA451C03F6EBF7CB2A040C022A81ABD1AA451C06FB88FDC9AA040C087191A4F04A451C06DA818E76FA040C04033880FECA351C0EBAC16D863A040C047551344DDA351C0616F62484EA040C04434BA83D8A351C02788BA0F40A040C0344B02D4D4A351C0EDD45C6E30A040C0BCCCB051D6A351C092B3B0A71DA040C0B8AE9811DEA351C003ED0E2906A040C0FDF50A0BEEA351C057410C74ED9F40C0FF7A8505F7A351C0CCB22781CD9F40C00A0F9A5DF7A351C0C80C54C6BF9F40C01973D712F2A351C0F01472A59E9F40C00AA1832EE1A351C0EBC6BB23639F40C006465ED6C4A351C0E831CA332F9F40C094675E0EBBA351C0CA5356D3F59E40C020D3DA34B6A351C076A8A624EB9E40C0BFF4F6E7A2A351C072874D64E69E40C06CB1DB6795A351C0744012F6ED9E40C0E961687572A351C0F9D7F2CAF59E40C0999A046F48A351C063F20698F99E40C0E42D573F36A351C05B7C0A80F19E40C0596E693524A351C0C87DAB75E29E40C0E7525C55F6A251C07102D369DD9E40C0F699B33EE5A251C02448A5D8D19E40C06688635DDCA251C09B8F6B43C59E40C07233DC80CFA251C00F7C0C569C9E40C06BD784B4C6A251C07AE1CE85919E40C01F9F909DB7A251C09EEBFB70909E40C009C21550A8A251C01EC6A4BF979E40C094BC3AC780A251C0603AADDBA09E40C08869DFDC5FA251C05F0CE544BB9E40C09F7422C154A251C0889FFF1EBC9E40C0C72E51BD35A251C0E622BE13B39E40C0C40776FC17A251C0A81ABD1AA09E40C0874D64E602A251C045BDE0D39C9E40C0F7CABC55D7A151C034D769A4A59E40C090F8156BB8A151C0BE892139999E40C0E2934E2498A151C0997FF44D9A9E40C0F3C7B4368DA151C079793A57949E40C0CF66D5E76AA151C08CF50D4C6E9E40C0BE2F2E5569A151C083FA96395D9E40C068E89FE062A151C04E7FF623459E40C0DD79E2395BA151C091ED7C3F359E40C04EB340BB43A151C07CF31B261A9E40C039D6C56D34A151C086AE44A0FA9D40C0A46FD23428A151C02C0C91D3D79D40C009FEB7921DA151C01E54E23AC69D40C083DE1B4300A151C006D50627A29D40C04BB0389CF9A051C02C2AE274929D40C09B030473F4A051C008C90226709D40C0FAF19716F5A051C0E5EC9DD1569D40C0B4AD669DF1A051C04487C091409D40C04CAAB69BE0A051C0CC46E7FC149D40C092054CE0D6A051C03A596ABDDF9C40C073B8567BD8A051C0AB92C83EC89C40C0FC8A355CE4A051C0CFBA46CB819C40C0096D3997E2A051C0B952CF82509C40C0E8323509DEA051C01C42959A3D9C40C0514A0856D5A051C0E25AED612F9C40C03EE94482A9A051C057E9EE3A1B9C40C0E44C13B69FA051C033C2DB83109C40C01F0E12A27CA051C01F9E25C8089C40C008E3A7716FA051C01D0247020D9C40C0223999B855A051C0D7F7E120219C40C0ADA1D45E44A051C00801F9122A9C40C07787140324A051C0E84B6F7F2E9C40C007793D9814A051C0EE258DD13A9C40C0A54C6A6803A051C0A51133FB3C9C40C0183F8D7BF39F51C0DF8AC404359C40C008AEF204C29F51C0EBE1CB44119C40C061C26856B69F51C01DE56036019C40C0D3669C86A89F51C094F8DC09F69B40C087E0B88C9B9F51C0252191B6F19B40C0A2EF6E65899F51C0BA6A9E23F29B40C02DD0EE90629F51C08B8862F2069C40C0890CAB78239F51C08DD31055F89B40C044A852B3079F51C0317E1AF7E69B40C04A79AD84EE9E51C0908653E6E69B40C036CAFACDC49E51C06A317898F69B40C0FFAF3A72A49E51C01AF8510DFB9B40C04A404CC2859E51C02F6D382C0D9C40C02159C0046E9E51C0DC80CF0F239C40C05EBC1FB75F9E51C03E42CD902A9C40C0CFDBD8EC489E51C0C85C19541B9C40C0A5DDE8633E9E51C0D3687231069C40C04B3E7617289E51C0B5C4CA68E49B40C0E23AC615179E51C06C088ECBB89B40C0663387A4169E51C07D0569C6A29B40C01B9DF3531C9E51C04E7B4ACE899B40C098A432C51C9E51C0876F61DD789B40C043C5387F139E51C06F6589CE329B40C0C7BDF90D139E51C0806264C91C9B40C0F48B12F4179E51C044A51133FB9A40C0AD1397E3159E51C06F490ED8D59A40C0AE0D15E3FC9D51C0A6272CF1809A40C056B950F9D79D51C062D7F6764B9A40C04AEEB089CC9D51C0F81A82E3329A40C05AA0DD21C59D51C05E0EBBEF189A40C07FDE54A4C29D51C0213A048E049A40C0E2218C9FC69D51C0A038807EDF9940C0B43C0FEECE9D51C0F8FE06EDD59940C059A65F22DE9D51C01D71C806D29940C0492BBEA1F09D51C0D7DB662AC49940C06CB3B112F39D51C051BF0B5BB39940C05471E316F39D51C047567E198C9940C057410C74ED9D51C02810768A559940C02D6002B7EE9D51C0F38E5374249940C09964E42CEC9D51C0986DA7AD119940C05E2F4D11E09D51C0997E8978EB9840C00F0D8B51D79D51C052B5DD04DF9840C06AA33A1DC89D51C076340EF5BB9840C0B45A608F899D51C055185B08729840C015C5ABAC6D9D51C00AA359D93E9840C01F865627679D51C0978DCEF9299840C0F4A44C6A689D51C045F30016F99740C0DA9255116E9D51C0F81BEDB8E19740C06DA818E76F9D51C0FC19DEACC19740C0E21FB6F4689D51C0B56E83DA6F9740C0A70705A5689D51C0FE7C5BB0549740C0D2393FC5719D51C0FC389A232B9740C03B8BDEA9809D51C09B3DD00A0C9740C0431EC18D949D51C0F12DAC1BEF9640C0BD6F7CED999D51C0F24410E7E19640C08DB7955E9B9D51C09BAC510FD19640C0D1764CDD959D51C09A0AF148BC9640C0992B836A839D51C07862D68BA19640C04DA25EF0699D51C050FD8348869640C0D0436D1B469D51C08A027D224F9640C036785F950B9D51C0EBC4E578059640C0744694F6069D51C0111AC1C6F59540C04F081D74099D51C07AC6BE64E39540C07FFACF9A1F9D51C0F33B4D66BC9540C0371AC05B209D51C0FC8EE1B19F9540C02F8A1EF8189D51C062821ABE859540C010069E7B0F9D51C0EBE3A1EF6E9540C09F211CB3EC9C51C014B2F336369540C05A457F68E69C51C0174850FC189540C0B325AB22DC9C51C01555BFD2F99440C022C66B5ED59C51C0C1A90F24EF9440C05D6DC5FEB29C51C0793E03EACD9440C0EE5BAD13979C51C021E7FD7F9C9440C0C443183F8D9C51C00EF7915B939440C05DDC4603789C51C09D2CB5DE6F9440C078EE3D5C729C51C06479573D609440C0EA7B0DC1719C51C0EE93A300519440C038842A357B9C51C099D87C5C1B9440C03F8F519E799C51C0A148F7730A9440C0D3872EA86F9C51C08ECD8E54DF9340C09F91088D609C51C0DD7BB8E4B89340C0790261A7589C51C0FAB836548C9340C03EB0E3BF409C51C03FADA23F349340C0C9E7154F3D9C51C09D47C5FF1D9340C08DCF64FF3C9C51C0E7559DD5029340C07F85CC95419C51C0ECA4BE2CED9240C0C18EFF02419C51C0B325AB22DC9240C033E202D0289C51C0AE450BD0B69240C09D0DF967069C51C09BE7887C979240C05471E316F39B51C01059A489779240C094F59B89E99B51C0F86BB2463D9240C07EC7F0D8CF9B51C0D124B1A4DC9140C07D76C075C59B51C0CEA623809B9140C0F2B6D26BB39B51C0D8101C97719140C0A4C519C39C9B51C08E5A61FA5E9140C088F71C588E9B51C0EF906280449140C0B2F2CB608C9B51C00475CAA31B9140C0FB3A70CE889B51C0FB7953910A9140C04DA25EF0699B51C076172829B09040C04C3448C1539B51C0B32616F88A9040C0AD872F13459B51C032C7F2AE7A9040C0A2F0D93A389B51C02B85402E719040C09D2ADF33129B51C0A6ED5F59699040C089CF9D60FF9A51C0593332C85D9040C0B79A75C6F79A51C0EB724A404C9040C0D8B79388F09A51C09BE271512D9040C049BA66F2CD9A51C04B9352D0ED8F40C0C8409E5DBE9A51C0430070ECD98F40C031EA5A7B9F9A51C03E26529ACD8F40C0DF8C9AAF929A51C05531957EC28F40C07AC4E8B9859A51C016DEE522BE8F40C0AB5FE97C789A51C0F5F411F8C38F40C0E92ADD5D679A51C019CBF44BC48F40C087FBC8AD499A51C0C9570229B18F40C007B64AB0389A51C037AAD381AC8F40C0CB80B3942C9A51C08313D1AFAD8F40C0CBF5B6990A9A51C05FB87361A48F40C009C1AA7AF99951C094F947DFA48F40C0DCA16131EA9951C043588D25AC8F40C0360186E5CF9951C0B7EC10FFB08F40C05801BEDBBC9951C0C5025FD1AD8F40C076C3B645999951C08ACA8635958F40C0E816BA12819951C06B7D91D0968F40C0B70DA320789951C07F8461C0928F40C0ADF886C2679951C0BD18CA89768F40C0D921FE614B9951C0FD14C781578F40C0710168942E9951C08FFD2C96228F40C0BE33DAAA249951C0215A2BDA1C8F40C08B8BA372139951C0E97C7896208F40C03DB7D095089951C0174850FC188F40C0124E0B5EF49851C08864C8B1F58E40C00BD5CDC5DF9851C0CE6E2D93E18E40C0EEB5A0F7C69851C028D192C7D38E40C07D3F355EBA9851C0C6BE64E3C18E40C0F14BFDBCA99851C0CCB6D3D6888E40C0348639419B9851C0D2393FC5718E40C0C49448A2979851C06902452C628E40C0B343FCC3969851C08BFCFA21368E40C098FA7953919851C0D82B2CB81F8E40C0471FF301819851C023A298BC018E40C0ADFBC742749851C077137CD3F48D40C0B3B5BE48689851C0A933F790F08D40C0F0C4AC17439851C06E35EB8CEF8D40C0865968E7349851C0E9BAF083F38D40C08BC56F0A2B9851C087F9F202EC8D40C0C0B2D2A4149851C060C8EA56CF8D40C0CA6ABA9EE89751C01F2BF86D888D40C0F24410E7E19751C0AD4F39268B8D40C0187D0569C69751C04301DBC1888D40C07F87A2409F9751C0A98592C9A98D40C059DB148F8B9751C0E34F5436AC8D40C0118DEE20769751C0BB0D6ABFB58D40C0D49E9273629751C030D63730B98D40C0CC7D7214209751C05EA10F96B18D40C0D6355A0EF49651C0BA6B09F9A08D40C052B5DD04DF9651C00ABC934F8F8D40C0C7F2AE7AC09651C044696FF0858D40C0A81ABD1AA09651C05396218E758D40C0ACC77DAB759651C03CA24275738D40C051F701486D9651C0020CCB9F6F8D40C087E123624A9651C0D8B969334E8D40C04B581B63279651C08E209562478D40C0DAE1AFC91A9651C0AA807B9E3F8D40C0732F302B149651C0FAEDEBC0398D40C075914259F89551C03B35971B0C8D40C0CF108E59F69551C055BFD2F9F08C40C0800BB265F99551C04963B48EAA8C40C06A17D34CF79551C0766F4562828C40C04FE8F527F19551C0E1EB6B5D6A8C40C0B0045262D79551C0352905DD5E8C40C0185DDE1CAE9551C0C7B94DB8578C40C024B726DD969551C01878EE3D5C8C40C0705B5B785E9551C0F549EEB0898C40C07138F3AB399551C0EE06D15AD18C40C0F1F274AE289551C06747AAEFFC8C40C0315D88D51F9551C007280D350A8D40C02A1BD654169551C0E50AEF72118D40C0CC290131099551C0A3E716BA128D40C0DF516342CC9451C016C3D501108D40C0CEC64ACCB39451C0FCFECD8B138D40C06475ABE7A49451C0E1D231E7198D40C056D4601A869451C00BF148BC3C8D40C05DF92CCF839451C0F3E505D8478D40C0FED64E94849451C0978FA4A4878D40C09D6340F67A9451C0EF54C03DCF8D40C0EA95B20C719451C0492BBEA1F08D40C0D65416855D9451C0A86DC328088E40C028D6A9F23D9451C09D103AE8128E40C093382BA2269451C0F2D24D62108E40C0F6F065A2089451C08F8CD5E6FF8D40C073F56393FC9351C073F22213F08D40C08B4E965AEF9351C0AED3484BE58D40C00C5A48C0E89351C0A4C16D6DE18D40C0E141B3EBDE9351C032E6AE25E48D40C0D7DEA7AAD09351C062BB7B80EE8D40C04815C5ABAC9351C03E42CD902A8E40C01A34F44F709351C02881CD39788E40C062F4DC42579351C084B9DDCB7D8E40C0BBD1C77C409351C0A1815836738E40C0ECA012D7319351C0849CF7FF718E40C03CDA38622D9351C07AFEB4519D8E40C082CAF8F7199351C078B988EFC48E40C0B87361A4179351C0F52B9D0FCF8E40C0E95F92CA149351C09F1EDB32E08E40C07D5BB054179351C0F41ABB44F58E40C0CB129D65169351C0118B1876188F40C033A83638119351C074EE76BD348F40C057AF22A3039351C0B1C22D1F498F40C041EF8D21009351C02F35423F538F40C0CF2D7425029351C0A88B14CAC28F40C0183F8D7BF39251C0397F130A119040C0725303CDE79251C04450357A359040C05AD76839D09251C0397EA834629040C0B0CA85CABF9251C05B43A9BD889040C0FD169D2CB59251C0519FE40E9B9040C0FDF675E09C9251C03DD2E0B6B69040C015C5ABAC6D9251C081053065E09040C04225AE635C9251C091D442C9E49040C00C790437529251C00839EFFFE39040C00B0BEE073C9251C055850662D99040C078F2E9B12D9251C0A8DF85ADD99040C020D26F5F079251C0AE7FD767CE9040C09FCDAACFD59151C08FFE976BD19040C0A7785C548B9151C0DC7EF964C59040C0F3599E07779151C0DC4AAFCDC69040C0DD96C805679151C0D9976C3CD89040C039471D1D579151C059E02BBAF59040C06490BB08539151C09850C1E1059140C0087250C24C9151C0132D793C2D9140C0363D2828459151C02A8F6E84459140C02C2B4D4A419151C08A73D4D1719140C000C80913469151C0E564E256419240C08E57207A529151C0A16AF46A809240C0F31FD26F5F9151C0AF21382EE39240C06B9E23F25D9151C0F488D1730B9340C079E8BB5B599151C08670CCB2279340C01409A69A599151C0F3E505D8479340C01E1B81785D9151C0F65D11FC6F9340C0B51A12F7589151C07A6F0C01C09340C0FE481119569151C0B9DFA128D09340C0ABE80FCD3C9151C05C04C6FA069440C096766A2E379151C089601C5C3A9440C0882CD2C43B9151C004029D499B9440C0541C075E2D9151C0193C4CFBE69440C0EDB776A2249151C06798DA52079540C009FEB7921D9151C0DD7D8E8F169540C050A73CBA119151C088D860E1249540C08F72309B009151C00821205F429540C01689096AF89051C05A8121AB5B9540C04BCADDE7F89051C0C26B97361C9640C088307E1AF79051C00116F9F5439640C0D8BAD408FD9051C0BC04A73E909640C08E588B4F019151C0098B8A389D9640C0DAAA24B20F9151C0350A4966F59640C0FA7C9411179151C0508D976E129740C01FA16648159151C035B8AD2D3C9740C054ABAFAE0A9151C0B2135E82539740C09694BBCFF19051C0B9C32632739740C0A794D74AE89051C00229B16B7B9740C02D40DB6AD69051C0F37684D3829740C030B95164AD9051C01EFD2FD7A29740C05C9198A0869051C0299485AFAF9740C0CBA0DAE0449051C0F2EA1C03B29740C0A779C7293A9051C0664B5645B89740C0EE224C512E9051C07C28D192C79740C03E59315C1D9051C08236397CD29740C0D2FD9C82FC8F51C0E55FCB2BD79740C03BAA9A20EA8F51C093A7ACA6EB9740C0215B96AFCB8F51C036583849F39740C067994528B68F51C0CBA145B6F39740C0A6811FD5B08F51C0730F09DFFB9740C0DBA50D87A58F51C0E76F4221029840C078962023A08F51C058E36C3A029840C07B32FFE89B8F51C00859164CFC9740C05E81E849998F51C09DB98784EF9740C0179E978A8D8F51C0CC26C0B0FC9740C0978FA4A4878F51C01A321EA5129840C082035ABA828F51C085285FD0429840C0707B82C4768F51C01CEA77616B9840C0AC730CC85E8F51C09BFEEC478A9840C0912A8A57598F51C0D6E59480989840C08B87F71C588F51C0DC7EF964C59840C0593332C85D8F51C01E335019FF9840C03AE63C635F8F51C0710168942E9940C04F3BFC35598F51C05C1D0071579940C0E277D32D3B8F51C0F73FC05AB59940C0641F6459308F51C0EF54C03DCF9940C0A182C30B228F51C0207BBDFBE39940C0D80E46EC138F51C0433A3C84F19940C0E1B20A9B018F51C0FD12F1D6F99940C0D87DC7F0D88E51C0185C7347FF9940C009336DFFCA8E51C0A9A10DC0069A40C0A857CA32C48E51C07A6EA12B119A40C0B2F50CE1988E51C0E5637781929A40C01BB96E4A798E51C076FF58880E9B40C0D63730B9518E51C00AF7CABC559B40C060B01BB62D8E51C098F738D3849B40C04698A25C1A8E51C08962F206989B40C017D7F84CF68D51C064CC5D4BC89B40C009707A17EF8D51C0F12A6B9BE29B40C01B0FB6D8ED8D51C06C98A1F1449C40C0F4FDD478E98D51C0EBFD463B6E9C40C0
16	Lo Espejo	0106000020E610000001000000010300000001000000100000005DBF60376CAC51C0603B18B14FC040C0E770ADF6B0AB51C042959A3DD0C040C08D2958E36CAB51C0E8DA17D00BC140C09013268C66AB51C00458E4D70FC140C0B4C9E1934EAB51C0FD32182312C140C0EE43DE72F5AA51C07632384A5EC140C02C280CCA34AB51C08655BC9179C240C0DBA6785C54AB51C011001C7BF6C240C08C31B08EE3AB51C079B29B19FDC440C09AB1683A3BAD51C0A7E8482EFFC340C0C896E5EB32AD51C0DA0418963FC340C02FF834272FAD51C0EEE87FB916C340C034BA83D899AC51C08FC4CBD3B9C040C00516C09481AC51C00133DFC14FC040C0062D246074AC51C021E868554BC040C05DBF60376CAC51C0603B18B14FC040C0
17	Lo Prado	0106000020E61000000100000001030000000100000019000000FDA02E5228AD51C00A85083884BA40C087A3AB7477AD51C08C868C47A9BA40C0139D6516A1AD51C0E2016553AEBA40C03944DC9C4AAF51C0015130630ABA40C01406651A4DAF51C0628731E9EFB940C01DCA501553AF51C00EA48B4D2BB940C0310BED9C66AF51C08A3A730F09B940C0E5D5390664AF51C027A3CA30EEB840C09DF529C764AF51C02D211FF46CB840C0BE2F2E5569AF51C09626A5A0DBB740C09850C1E105AF51C09BAF928FDDB740C0944DB9C2BBAE51C015E46723D7B740C0C22FF5F3A6AE51C04E7ADFF8DAB740C0F549EEB089AE51C0CBA145B6F3B740C01AE0826C59AE51C03271AB2006B840C089CE328B50AE51C09B9141EE22B840C0CA1B60E63BAE51C01E8D43FD2EB840C0A2D3F36E2CAE51C0EB39E97DE3B740C03B8BDEA980AD51C0C6A354C213B840C0E57E87A240AD51C0B56CAD2F12B840C01EFB592C45AD51C04FE61F7D93B840C0EFAA07CC43AD51C05FD0420246B940C0A054FB743CAD51C08600E0D8B3B940C0991249F432AD51C0B35C363AE7B940C0FDA02E5228AD51C00A85083884BA40C0
18	Macul	0106000020E6100000010000000103000000010000001F00000070EB6E9EEAA451C0DB3521AD31BC40C056815A0C1EA551C0DAE4F04927BE40C015E3FC4D28A551C0085740A19EBE40C0FB04508C2CA551C08CD7BCAAB3BE40C067D5E76A2BA551C02B33A5F5B7BE40C0BF0B5BB395A551C01F6ADB300AC040C05378D0ECBAA551C0946A9F8EC7C040C0AE62F19BC2A551C0A96917D34CC140C00F2A711DE3A551C08542041C42C140C057EE056685A651C0EB353D2828C140C0D8F4A0A014A751C0DEE522BE13C140C0E2AE5E4546A751C0986DA7AD11C140C0FDDD3B6A4CA751C0B37C5D86FFC040C02B14E97E4EA751C0C76647AAEFC040C03ED00A0C59A751C05401F73C7FC040C0FB3DB14E95A751C090F9804067BE40C0F5BA4560ACA751C09085E81038BE40C0A43330F2B2A751C0E3A59BC420BE40C01D5A643BDFA751C0A46DFC89CABC40C0C7629B5434A651C0198EE733A0BC40C0067FBF982DA651C074417DCB9CBC40C01D3C139A24A651C072A59E05A1BC40C04337FB03E5A551C00F99F221A8BC40C070ECD97399A551C04818062CB9BC40C05A46EA3D95A551C01FB935E9B6BC40C093718C648FA551C0F73C7FDAA8BC40C0C022BF7E88A551C082A8FB00A4BC40C0C0B167CF65A551C06F8445459CBC40C0029EB47059A551C0A3409FC893BC40C0548B8862F2A451C0261AA4E029BC40C070EB6E9EEAA451C0DB3521AD31BC40C0
24	Providencia	0106000020E61000000100000001030000000100000033000000399B8E006EA551C0868DB27E33B740C0A0C552245FA551C02B31CF4A5AB740C0E316F37343A551C015E5D2F885B740C0C03FA54A94A551C09EEC66463FB840C0CE5147C7D5A551C040BE840A0EB940C00E130D52F0A551C04208C89750B940C0C3BCC79926A651C0E92B483316B940C0E3E2A8DC44A651C0207EFE7BF0B840C0B534B74258A651C07E1EA33CF3B840C06D54A70359A651C0E71BD13DEBB840C0A7E9B303AEA651C038F7578FFBB840C0C47C7901F6A651C0B131AF230EB940C00EBBEF181EA751C029D027F224B940C0C2137AFD49A751C004E3E0D231B940C07007EA9447A751C09966BAD749B940C031B3CF6394A751C0A9A3E36A64B940C034BA83D899A751C06E4E250340B940C0A0E238F06AA851C01F48DE3994B940C0A4E2FF8EA8A851C0758E01D9EBB740C0D33252EFA9A851C071E2AB1DC5B740C0C5538F34B8A851C01899805F23B740C0FD304278B4A851C0CFF9298E03B740C0E4A08499B6A851C0073F7100FDB640C0F5BA4560ACA851C0B1A6B228ECB640C0E1968FA4A4A851C023145B41D3B640C0C07630629FA851C00F48C2BE9DB640C03A9160AA99A851C0EE073C3080B640C0512E8D5F78A851C05E83BEF4F6B540C09278793A57A851C0DECCE847C3B540C017BCE82B48A851C05F268A90BAB540C0C00644882BA851C0791EDC9DB5B540C04837C2A222A851C08E59F624B0B540C0577BD80B05A851C0C30FCEA78EB540C0DAFF006BD5A751C034D593F947B540C04C361E6CB1A751C0F16778B306B540C0F0FACC599FA751C0B8AE9811DEB440C024809BC58BA751C06FD575A8A6B440C05114E81379A751C0A5BF97C283B440C02E01F8A754A751C04C512E8D5FB440C029E8F692C6A651C0747CB43863B440C0EE06D15AD1A651C08C4CC0AF91B440C0C5C72764E7A651C0710168942EB540C0ECF99AE5B2A651C0B0C8AF1F62B540C06F675F7990A651C0E09D7C7A6CB540C028D2FD9C82A651C04B3D0B4279B540C0A5BC564277A651C09B012EC896B540C0790261A758A651C001A3CB9BC3B540C07E37DDB243A651C0780DFAD2DBB540C0B9C4910722A651C0B1170AD80EB640C00B410E4A98A551C04E7D2079E7B640C0399B8E006EA551C0868DB27E33B740C0
19	Maipú	0106000020E610000001000000010300000001000000FC00000052EFA99CF6B051C0933655F7C8BA40C0EE5D83BEF4B051C0342E1C08C9BA40C0FB73D190F1B051C02BBEA1F0D9BA40C0486FB88FDCB051C059198D7C5EBB40C07DCC07043AAF51C0465B9544F6BB40C04CC3F01131AF51C0A12B11A8FEBB40C07940D9942BAF51C0677DCA3159BC40C00B293FA9F6AE51C057B5A4A31CBC40C0E44A3D0B42AE51C0B9E34D7E8BBC40C0390D51853FAE51C007D2C5A695BC40C0124A5F0839AE51C0938E72309BBC40C0FF791A3048AE51C02043C70E2ABD40C0984C158C4AAE51C051A3906456BD40C01EFE9AAC51AE51C0836BEEE87FBD40C0E1CE85915EAE51C0309C6B98A1BD40C0D4D2DC0A61AE51C076374F75C8BD40C0EE04FBAF73AE51C04696CCB1BCBD40C0A0504F1F81AE51C0774EB340BBBD40C005508C2C99AE51C0247F30F0DCBD40C031B610E4A0AE51C004FEF0F3DFBD40C0889CBE9EAFAE51C08944A165DDBD40C0E1B6B6F0BCAE51C0E9633E20D0BD40C08A5B0531D0AE51C0F1F09E03CBBD40C012DDB3AED1AE51C0DEC7D11C59BF40C0F4FA93F8DCAE51C054E1CFF066BF40C098FC4FFEEEAE51C07842AF3F89BF40C0F86F5E9CF8AE51C07444BE4BA9BF40C0774CDD955DAF51C0FDF7E0B54BC140C0B0A9F3A8F8AE51C0CD565EF23FC140C027BF45274BAE51C02EE411DC48C140C0209BE447FCAD51C0FC36C478CDC140C01475E61E12AE51C0033E3F8C10C240C04643C6A354AE51C0E014562AA8C240C025EA059FE6AE51C0BAF59A1E14C440C02EC901BB9AAF51C03F541A31B3C540C03161342BDBB051C0063065E080C840C0271763601DB151C032CB9E0436C940C0BFF2203D45B151C0D3A57F492AC940C00ED76A0F7BB151C0D95C35CF11C940C093533BC3D4B151C0191F662FDBC840C0D82B2CB81FB251C01FB935E9B6C840C0A33B889D29B251C03815A930B6C840C00685419946B251C0185A9D9CA1C840C0CD0182397AB251C04913EF004FC840C050C422861DB351C069A8514832C740C053B4722F30B351C0E485747808C740C0247D5A457FB351C08672A25D85C640C05439ED2939B451C02F17F19D98C540C0D237691A14B451C0C32D1F4949C540C0376F9C14E6B351C0B131AF230EC540C033DDEBA4BEB351C017A06D35EBC440C0AD6C1FF296B351C03B191C25AFC440C07B4963B48EB351C088484DBB98C440C0C8B260E28FB351C0274D83A279C440C0051901158EB351C0B37E33315DC440C088F4DBD781B351C0F3CB608C48C440C01616DC0F78B351C0B30A9B012EC440C0B727486C77B351C0D23AAA9A20C440C043FE99417CB351C06744696FF0C340C0D84AE82E89B351C0E4F736FDD9C340C0126C5CFFAEB351C054C90050C5C340C0E04BE141B3B351C0ADF71BEDB8C340C02DCF83BBB3B351C0E4326E6AA0C340C0006F8104C5B351C0D6390664AFC340C05B79C9FFE4B351C025B37A87DBC340C0E5D3635B06B451C0BD8BF7E3F6C340C085B4C6A013B451C02B1895D409C440C0F92EA52E19B451C041F50F2219C440C025AFCE3120B451C0056B9C4D47C440C03D0E83F92BB451C00B62A06B5FC440C02FE1D05B3CB451C053B0C6D974C440C0AD872F1345B451C0CA1AF5108DC440C0F3E8465854B451C0F1D6F9B7CBC440C0AE2990D959B451C0FDA19927D7C440C0FCFD62B664B451C039252026E1C440C012F5824F73B451C0E7FEEA71DFC440C0530438BD8BB451C01A36CAFACDC440C0B37DC85BAEB451C09C14E63DCEC440C0817A336ABEB451C095D233BDC4C440C0A1698995D1B451C0B587BD50C0C440C073840CE4D9B451C0DBDC989EB0C440C05B96AFCBF0B451C02AC58EC6A1C440C0DFF94509FAB451C065C39ACAA2C440C078B5DC9909B551C0E622BE13B3C440C0747D1F0E12B551C06344A2D0B2C440C04B3E761728B551C0224F92AE99C440C09F573CF548B551C014CB2DAD86C440C0DEC7D11C59B551C0AF05BD3786C440C00229B16B7BB551C02F89B3226AC440C001DE02098AB551C09A3FA6B569C440C058AA0B7899B551C0FD6838656EC440C014D1AFAD9FB551C071C971A774C440C0C974E8F4BCB551C010255AF278C440C0357C0BEBC6B551C07095271076C440C0F0DC7BB8E4B551C0D384ED2763C440C0FFAECF9CF5B551C0520E661360C440C0FF2268CC24B651C0C8444AB379C440C06B6116DA39B651C0546F0D6C95C440C0ADC1FBAA5CB651C07B4FE5B4A7C440C0FBB2B45373B651C0BCC96FD1C9C440C0C3F2E7DB82B651C0F1F3DF83D7C440C09D66817687B651C0F2272A1BD6C440C0068195438BB651C0A626C11BD2C440C06B4606B98BB651C0A3CB9BC3B5C440C01BD9959691B651C04CE2AC889AC440C06C97361C96B651C039F2406491C440C06E8786C5A8B651C0CAFD0E4581C440C0E17F2BD9B1B651C019E6046D72C440C0D97A8670CCB651C0C8B3CBB73EC440C0BEBC00FBE8B651C05E83BEF4F6C340C051BB5F05F8B651C09B00C3F2E7C340C0E90E62670AB751C0AA7EA5F3E1C340C0EB1B98DC28B751C08F52094FE8C340C0BCEB6CC83FB751C07E384888F2C340C0FBAF73D366B751C06E35EB8CEFC340C0BEA085048CB751C0E92807B309C440C00874266DAAB751C0E33785950AC440C00A647616BDB751C08505F7031EC440C0439259BDC3B751C03E42CD902AC440C0F20A444FCAB751C076A4FACE2FC440C05721E527D5B751C053CE177B2FC440C05DFE43FAEDB751C0D106600322C440C0F758FAD005B851C092B3B0A71DC440C0B2683A3B19B851C0E5F0492712C440C0F81A82E332B851C0F27B9BFEECC340C0ECBDF8A23DB851C05CAD1397E3C340C0CEDE196D55B851C0C5AA4198DBC340C03C855CA967B851C0766B990CC7C340C01A34F44F70B851C09CDD5A26C3C340C060E63BF889B851C06D020CCB9FC340C0265305A392B851C0268A90BA9DC340C0085740A19EB851C04D81CCCEA2C340C08E739B70AFB851C0842A357BA0C340C0DAAB8F87BEB851C0AD6C1FF296C340C0FC53AA44D9B851C0EA7B0DC171C340C0F969DC9BDFB851C0AAD72D0263C340C001FA7DFFE6B851C07E6E68CA4EC340C0336B2920EDB851C0C6C37B0E2CC340C03EE8D9ACFAB851C069E388B5F8C240C0CF2D742502B951C0EDD808C4EBC240C00D501A6A14B951C0F54883DBDAC240C022A81ABD1AB951C0218FE046CAC240C0EBE40CC51DB951C03815A930B6C240C0BC94BA641CB951C0E02BBAF59AC240C071E481C822B951C0F836FDD98FC240C0A321E3512AB951C02A8BC22E8AC240C0B6F7A92A34B951C0B613252191C240C04D4BAC8C46B951C0C59107228BC240C0DD42572250B951C080643A747AC240C0AE635C7171B951C0C651B9895AC240C0CE52B29C84B951C00C73823639C240C091291F82AAB951C0E50E9BC8CCC140C054AC1A84B9B951C08E76DCF0BBC140C0292504ABEAB951C071AFCC5B75C140C01407D0EFFBB951C0EC17EC866DC140C0D026874F3ABA51C0EF737CB438C140C041B7973446BA51C0A47213B534C140C0EC2E505260BA51C0FAB9A1293BC140C0876C205D6CBA51C0786000E143C140C0CAFD0E4581BA51C02995F0845EC140C0AC014A438DBA51C0508C2C9963C140C029CB10C7BABA51C03677F4BF5CC140C07DAD4B8DD0BA51C0CDAD105663C140C0CCB8A981E6BA51C056B77A4E7AC140C0198D7C5EF1BA51C0626534F279C140C031EC3026FDBA51C0A56B26DF6CC140C0849A215514BB51C0EE224C512EC140C094861A8524BB51C0766D6FB724C140C027D9EA724ABB51C0D2544FE61FC140C0D66EBBD05CBB51C04DBD6E1118C140C014268C6665BB51C01B800D8810C140C0C3EFA65B76BB51C0ABE97AA2EBC040C02750C42286BB51C099D6A6B1BDC040C0431B800D88BB51C0ECC20FCEA7C040C08C2FDAE385BB51C024B891B245C040C0B8921D1B81BB51C0A31EA2D11DC040C060AC6F6072BB51C02504ABEAE5BF40C02FA3586E69BB51C0D82C978DCEBF40C09983A0A355BB51C07EA7C98CB7BF40C0153AAFB14BBB51C0B0AA5E7EA7BF40C000C8091346BB51C00DA9A27895BF40C00EF8FC3042BB51C06BB8C83D5DBF40C03FFED2A23EBB51C0B5C6A01342BF40C0E547FC8A35BB51C00932022A1CBF40C0D3DC0A6135BB51C0AC74779D0DBF40C0990F087426BB51C078EDD286C3BE40C0E09EE74F1BBB51C045DAC69FA8BE40C0A680B4FF01BB51C0BA4BE2AC88BE40C0478FDFDBF4BA51C0780B24287EBE40C0904946CEC2BA51C02B85402E71BE40C00DC68844A1BA51C03F8C101E6DBE40C02096CD1C92BA51C01FBAA0BE65BE40C0543541D47DBA51C0B7B6F0BC54BE40C04850FC1873BA51C01AA6B6D441BE40C026C5C72764BA51C030A182C30BBE40C07FD93D7958BA51C074435376FABD40C045D8F0F44ABA51C0DFA815A6EFBD40C085EE92382BBA51C04CAAB69BE0BD40C079B29B19FDB951C06C425A63D0BD40C041834D9D47B951C015376E313FBD40C0CB2C42B115B951C088F546AD30BD40C0C74CA25EF0B851C02330D63730BD40C07DCA3159DCB851C04FB0FF3A37BD40C0DBC2F352B1B851C0BFBB95253ABD40C0EDBC8DCD8EB851C03333333333BD40C0C0779B374EB851C03123BC3D08BD40C0AB97DF6932B851C0D5EAABAB02BD40C074CE4F711CB851C0DFFC868906BD40C0433D7D04FEB751C05837DE1D19BD40C0F224E99AC9B751C049A297512CBD40C02E3718EAB0B751C0B071FDBB3EBD40C04E7CB5A338B751C09CA4F9635ABD40C023D923D40CB751C0DAACFA5C6DBD40C01973D712F2B651C025AE635C71BD40C0D1EAE40CC5B651C0CF328B506CBD40C05342B0AA5EB651C09E7AA4C16DBD40C083C30B2252B651C01A170E8464BD40C0392A37514BB651C0A3957B8159BD40C0EE76BD3445B651C0261DE56036BD40C0D177B7B244B651C03DD175E107BD40C00B60CAC001B651C027F6D03E56BC40C07A34D593F9B551C0FF2268CC24BC40C01C5DA5BBEBB551C09E0AB8E7F9BB40C05B5F24B4E5B551C0881057CEDEBB40C0CCB22781CDB551C0484F9143C4BB40C0FE9B1727BEB551C0EAAEEC82C1BB40C0560E2DB29DB551C029CE5147C7BB40C08BC1C3B46FB551C0D252793BC2BB40C09F71E14048B551C0CBF3E0EEACBB40C0A2D3F36E2CB551C08D08C6C1A5BB40C08602B68311B551C0DB8827BB99BB40C017D4B7CCE9B451C04DD87E32C6BB40C0249A40118BB451C0B98E71C5C5BB40C0395E81E849B451C094331477BCBB40C0B3075A8121B451C05D50DF32A7BB40C051C1E10511B451C0207C28D192BB40C0A60C1CD0D2B351C05018946934BB40C09012BBB6B7B351C0EEE87FB916BB40C0FDF675E09CB351C07616BD5301BB40C0BCCD1B2785B351C0D009A1832EBB40C05F7B664980B351C0EE5C18E945BB40C02C499EEBFBB251C034D593F947BB40C0925CFE43FAB251C0D9D0CDFE40BB40C05471E316F3B251C088122D793CBB40C0EA3F6B7EFCB251C0685E0EBBEFBA40C0C85C19541BB251C001DF6DDE38BB40C065C22FF5F3B151C0C6E061DA37BB40C0E1F08288D4B151C0304CA60A46BB40C01172DEFFC7B151C080B9162D40BB40C040A54A94BDB151C080B9162D40BB40C051BCCADAA6B151C06FD575A8A6BA40C052EFA99CF6B051C0933655F7C8BA40C0
20	Ñuñoa	0106000020E6100000010000000103000000010000002C00000076C24B70EAA451C070B378B130BC40C0548B8862F2A451C0261AA4E029BC40C0029EB47059A551C0A3409FC893BC40C0C0B167CF65A551C06F8445459CBC40C0C022BF7E88A551C082A8FB00A4BC40C093718C648FA551C0F73C7FDAA8BC40C05A46EA3D95A551C01FB935E9B6BC40C070ECD97399A551C04818062CB9BC40C04337FB03E5A551C00F99F221A8BC40C01D3C139A24A651C072A59E05A1BC40C0067FBF982DA651C074417DCB9CBC40C0C7629B5434A651C0198EE733A0BC40C01D5A643BDFA751C0A46DFC89CABC40C0C4961E4DF5A751C036E9B6442EBC40C017450F7C0CA851C0228B34F10EBC40C003249A4011A851C0BDA8DDAF02BC40C0A0E238F06AA851C01F48DE3994B940C034BA83D899A751C06E4E250340B940C031B3CF6394A751C0A9A3E36A64B940C07007EA9447A751C09966BAD749B940C0C2137AFD49A751C004E3E0D231B940C00EBBEF181EA751C029D027F224B940C0C47C7901F6A651C0B131AF230EB940C0A7E9B303AEA651C038F7578FFBB840C06D54A70359A651C0E71BD13DEBB840C0B534B74258A651C07E1EA33CF3B840C0E3E2A8DC44A651C0207EFE7BF0B840C0C3BCC79926A651C0E92B483316B940C00E130D52F0A551C04208C89750B940C0CE5147C7D5A551C040BE840A0EB940C0C03FA54A94A551C09EEC66463FB840C0E316F37343A551C015E5D2F885B740C04EEE77280AA551C023111AC1C6B740C07841446ADAA451C0363B527DE7B740C0552E54FEB5A451C0DBDE6E490EB840C0408864C8B1A451C0F965304624B840C01F4B1FBAA0A451C053CC41D0D1B840C025CE8AA889A451C0FC8D76DCF0B940C09D4CDC2A88A451C088B839950CBA40C0A7CCCD37A2A451C08CF4A276BFBA40C0B4C876BE9FA451C0FD3383F8C0BA40C0E17CEA58A5A451C0F701486DE2BA40C02D095053CBA451C09357E71890BB40C076C24B70EAA451C070B378B130BC40C0
27	Quinta Normal	0106000020E610000001000000010300000001000000410000001E705D3123AD51C0F52D73BA2CB440C0102043C70EAD51C09642209738B440C054742497FFAC51C0475A2A6F47B440C024624A24D1AC51C088DA368C82B440C089EDEE01BAAC51C0FE4465C39AB440C0645B069CA5AC51C047B071FDBBB440C0AA4885B185AC51C0064CE0D6DDB440C04F5B238271AC51C080D767CEFAB440C0E9279CDD5AAC51C059880E8123B540C00858AB764DAC51C09F7422C154B540C07C98BD6C3BAC51C07689EAAD81B540C0077C7E1821AC51C0AD8905BEA2B540C04E9D47C5FFAB51C008944DB9C2B540C0149337C0CCAB51C066BFEE74E7B540C09CC0745AB7AB51C0662D05A4FDB540C0C972124A5FAB51C0A5DDE8633EB640C0EC4CA1F31AAB51C0EDD3F19881B640C069FD2D01F8AA51C07120240B98B640C08FA67A32FFAA51C08ECA4DD4D2B640C0649126DE01AB51C0C6DB4AAFCDB640C02F36AD1402AB51C01E8B6D52D1B640C02F151BF33AAB51C0492F6AF7ABB640C0999D45EF54AB51C0548CF337A1B640C096D05D1267AB51C0FA0CA837A3B640C03FA9F6E978AB51C0B66AD784B4B640C055A0168387AB51C096236420CFB640C0A5F622DA8EAB51C03BAA9A20EAB640C01BF33AE290AB51C0E621533E04B740C050FD834886AB51C002F390291FB840C04D81CCCEA2AB51C0E82E89B322B840C06B80D250A3AB51C095490D6D00B840C066DAFE9595AB51C090C01F7EFEB740C03A5D16139BAB51C022FAB5F5D3B740C08A58C4B0C3AB51C00EDC813AE5B740C05B087250C2AB51C03F1F65C405B840C0459C4EB2D5AB51C0382EE3A606B840C0E69315C3D5AB51C0352A70B20DB840C0DB6AD619DFAB51C05664744012B840C00B09185DDEAB51C0AFB5F7A92AB840C08F37F92D3AAC51C067F2CD3637B840C021E527D53EAC51C0F1129CFA40B840C00821205F42AC51C038BF61A241B840C0FF93BF7B47AC51C076A8A624EBB840C045D8F0F44AAC51C0E3344415FEB840C0072461DF4EAC51C0BC5983F755B940C088821953B0AC51C07E6E68CA4EB940C0616C21C841AD51C0DDCD531D72B940C08F6E844545AD51C03D81B053ACB840C0E57E87A240AD51C0B56CAD2F12B840C03B8BDEA980AD51C0C6A354C213B840C000A8E2C62DAE51C00262122EE4B740C06ABC749318AE51C05567B5C01EB740C061A417B5FBAD51C024B891B245B640C09A95ED43DEAD51C079E57ADB4CB540C059A31EA2D1AD51C04260E5D022B540C0DB6AD619DFAD51C02E7079AC19B540C0FB7953910AAE51C00EF62686E4B440C0E4F90CA837AE51C057B3CEF8BEB440C0E3FC4D2844AE51C09B559FABADB440C03481221631AE51C0E884D04197B440C015C616821CAE51C0081D740987B440C0EE0912DBDDAD51C0554CA59F70B440C07C9A931799AD51C06F7F2E1A32B440C03DD68C0C72AD51C00EBE30992AB440C01E705D3123AD51C0F52D73BA2CB440C0
28	Recoleta	0106000020E6100000010000000103000000010000003A00000027F8A6E9B3A951C083F755B950B740C07347FFCBB5A951C0D5928E7230B740C0731074B4AAA951C05E48878730B640C0166D8E739BA951C005C58F3177B540C00E4E44BFB6A951C08CDB68006FB540C0B70C384BC9A951C0D3872EA86FB540C08E93C2BCC7A951C078279F1EDBB440C094A12AA6D2A951C066BCADF4DAB440C0ED9E3C2CD4A951C0950D6B2A8BB440C08202EFE4D3A951C0CD936B0A64B440C08BA9F413CEA951C00E83F92B64B440C0D960E124CDA951C04DC0AF9124B440C0BAF94674CFA951C0651C23D923B440C091B41B7DCCA951C061C1FD8007B440C093E4B9BE0FAA51C05E49F25CDFB340C042942F6821AA51C04A0A2C8029B340C09A40118B18AA51C0A20BEA5BE6B240C0C959D8D30EAA51C0B2D6506A2FB240C0B0AF75A911AA51C0EEEBC03923B240C09D103AE812AA51C036B05582C5B140C0058C2E6F0EAA51C0E38A8BA372B140C020D5B0DF13AA51C006F4C29D0BB140C0FF1F274C18AA51C0976F7D586FB040C07E8CB96B09AA51C022E2E65432B040C0711FB935E9A951C0BEBED6A546B040C068942EFD4BA951C040BFEFDFBCB040C0D655815A0CA951C0DEAB5626FCB040C0B2D6506A2FA851C038F3AB3940B240C097AE601BF1A751C05CAB3DEC85B240C01C23D923D4A751C05EBBB4E1B0B240C087A2409FC8A751C0C9AB730CC8B240C064213A048EA751C09B5AB6D617B340C0A3CD716E13A751C07AA9D898D7B340C052465C001AA751C061C1FD8007B440C04E5FCFD72CA751C0DDEEE53E39B440C050FEEE1D35A751C0B344679945B440C0B81E85EB51A751C0EEB089CC5CB440C05114E81379A751C0A5BF97C283B440C024809BC58BA751C06FD575A8A6B440C0F0FACC599FA751C0B8AE9811DEB440C04C361E6CB1A751C0F16778B306B540C0DAFF006BD5A751C034D593F947B540C0577BD80B05A851C0C30FCEA78EB540C04837C2A222A851C08E59F624B0B540C0C00644882BA851C0791EDC9DB5B540C017BCE82B48A851C05F268A90BAB540C09278793A57A851C0DECCE847C3B540C0512E8D5F78A851C05E83BEF4F6B540C03A9160AA99A851C0EE073C3080B640C0C07630629FA851C00F48C2BE9DB640C0E1968FA4A4A851C023145B41D3B640C0F5BA4560ACA851C0B1A6B228ECB640C0E4A08499B6A851C0073F7100FDB640C0FD304278B4A851C0CFF9298E03B740C0C5538F34B8A851C01899805F23B740C09143C4CDA9A851C050C58D5BCCB740C06BB6F292FFA851C0F299EC9FA7B740C027F8A6E9B3A951C083F755B950B740C0
21	Padre Hurtado	0106000020E610000001000000010300000001000000020100001844A4A65DB651C0809A5AB6D6C940C01805C1E3DBB651C048E17A14AEC940C079AEEFC341B751C01840F850A2C940C066F50EB743B751C0664B5645B8C940C0A8ACA6EB89B751C02DE92807B3C940C0D2C43BC093B751C0C8D2872EA8C940C0EE940ED6FFB751C0312592E865CA40C0419AB1683AB851C015731074B4CA40C01E520C9068B851C0D5CF9B8A54CA40C0A2EC2DE57CB851C08D2958E36CCA40C05C77F35487B851C0F1BA7EC16ECA40C0615111A793B851C09A0B5C1E6BCA40C0B9718BF9B9B851C0D76A0F7BA1CA40C0F5F75278D0B851C095B6B8C667CA40C05F9A22C0E9B851C0AEBA0ED594CA40C0B0726891EDB851C055C03DCF9FCA40C0D6011077F5B851C02A3927F6D0CA40C0DFC5FB71FBB851C038A0A52BD8CA40C0BF61A2410AB951C0A643A7E7DDCA40C080457EFD10B951C0D28F8653E6CA40C0274BADF71BB951C048FAB48AFECA40C0F5108DEE20B951C0FDA02E5228CB40C0176536C824B951C01898158A74CB40C0FF25A94C31B951C0DB4E5B2382CB40C0747973B856B951C0CC79C6BE64CB40C016DF50F86CB951C02236583849CB40C0C170AE6186B951C0B8CA13083BCB40C0938AC6DADFB951C0526342CC25CB40C0C4995FCD01BA51C02592E86514CB40C0D3A23EC91DBA51C04C38F4160FCB40C0D28E1B7E37BA51C0C39CA04D0ECB40C03C2EAA4544BA51C0C689AF7614CB40C0CC28965B5ABA51C0795A7EE02ACB40C013F241CF66BA51C018EAB0C22DCB40C0DC9C4A0680BA51C01CEE23B726CB40C035EB8CEF8BBA51C0E4F38AA71ECB40C000C79E3D97BA51C0A6B73F170DCB40C0D61C2098A3BA51C03AB01C2103CB40C0FFE9060ABCBA51C0CD74AF93FACA40C08C65FA25E2BA51C03BFBCA83F4CA40C03ECE3461FBBA51C0842C0B26FECA40C05C1E6B4606BB51C01CB4571F0FCB40C033F9669B1BBB51C0FA7FD59123CB40C098FBE42840BB51C01A868F8829CB40C06956B60F79BB51C0E350BF0B5BCB40C0276A696E85BB51C02995F0845ECB40C0494C50C3B7BB51C0D2C8E7154FCB40C0849ECDAACFBB51C037C2A2224ECB40C04D2CF015DDBB51C0BEA4315A47CB40C0C007AF5DDABB51C0CAFB389A23CB40C05133A48AE2BB51C047E4BB94BACA40C060394206F2BB51C04D4A41B797CA40C0C078060DFDBB51C09D66817687CA40C06FD40AD3F7BB51C0632827DA55CA40C0A376BF0AF0BB51C0F4160FEF39CA40C00ABE69FAECBB51C077BB5E9A22CA40C02D944C4EEDBB51C0758E01D9EBC940C05D35CF11F9BB51C0EC67B114C9C940C0F6F065A208BC51C0A7E9B303AEC940C0F92EA52E19BC51C0E3E13D0796C940C0DFDE35E84BBC51C08FC2F5285CC940C07041B62C5FBC51C0B7627FD93DC940C004CB113290BC51C009168733BFC840C0D02B9E7AA4BC51C0E5D18DB0A8C840C037C478CDABBC51C04BAE62F19BC840C054C6BFCFB8BC51C0C05AB56B42C840C0A988D349B6BC51C0DEAE97A608C840C0DC10E335AFBC51C0486C770FD0C740C0B69E211CB3BC51C07EC4AF58C3C740C09DD497A59DBC51C0187AC4E8B9C740C071CCB22781BC51C08D08C6C1A5C740C04B00FE2955BC51C0A0FF1EBC76C740C055F833BC59BC51C06F2A52616CC740C0D367075C57BC51C0A9A3E36A64C740C08B33863941BC51C0F12C414640C740C0F374AE2825BC51C0FBE769C020C740C05BB6D61709BC51C0691D554D10C740C02F50526001BC51C0D061BEBC00C740C08C9FC6BDF9BB51C0B5A4A31CCCC640C0A933F790F0BB51C0B519A721AAC640C0EB1F4432E4BB51C0B18A37328FC640C04E7ADFF8DABB51C052B648DA8DC640C00E68E90AB6BB51C0ADFBC74274C640C016BEBED6A5BB51C0E2C8039145C640C0828B153598BB51C0287CB60E0EC640C04301DBC188BB51C075C8CD7003C640C074D0251C7ABB51C03F19E3C3ECC540C05E2A36E675BB51C0F18288D4B4C540C0452FA3586EBB51C0C005D9B27CC540C075CDE49B6DBB51C0348463963DC540C099A0866F61BB51C0058C2E6F0EC540C0505260014CBB51C01B9E5E29CBC440C0757632384ABB51C037C478CDABC440C071581AF851BB51C088F19A5775C440C065C405A051BB51C0632827DA55C440C0D9EA724A40BB51C04AD3A0681EC440C0390A100533BB51C08AAC3594DAC340C0D28BDAFD2ABB51C0CFDA6D179AC340C04FADBEBA2ABB51C0C9AF1F6283C340C0F374AE2825BB51C0B5519D0E64C340C09D2D20B41EBB51C0F9F36DC152C340C01A321EA512BB51C0E4F38AA71EC340C0BE13B35E0CBB51C086032159C0C240C0466117450FBB51C0C1ABE5CE4CC240C0719010E50BBB51C05B785E2A36C240C0620FED6305BB51C05AD6FD6321C240C095607138F3BA51C0DFC5FB71FBC140C0E6965643E2BA51C00EDC813AE5C140C0A643A7E7DDBA51C0B1868BDCD3C140C0F52EDE8FDBBA51C07BD7A02FBDC140C0AC00DF6DDEBA51C062BCE6559DC140C0F4FA93F8DCBA51C0916456EF70C140C07DAD4B8DD0BA51C0CDAD105663C140C029CB10C7BABA51C03677F4BF5CC140C0AC014A438DBA51C0508C2C9963C140C0CAFD0E4581BA51C02995F0845EC140C0876C205D6CBA51C0786000E143C140C0EC2E505260BA51C0FAB9A1293BC140C041B7973446BA51C0A47213B534C140C0D026874F3ABA51C0EF737CB438C140C01407D0EFFBB951C0EC17EC866DC140C0292504ABEAB951C071AFCC5B75C140C054AC1A84B9B951C08E76DCF0BBC140C091291F82AAB951C0E50E9BC8CCC140C0CE52B29C84B951C00C73823639C240C0AE635C7171B951C0C651B9895AC240C0DD42572250B951C080643A747AC240C04D4BAC8C46B951C0C59107228BC240C0B6F7A92A34B951C0B613252191C240C0A321E3512AB951C02A8BC22E8AC240C071E481C822B951C0F836FDD98FC240C0BC94BA641CB951C0E02BBAF59AC240C0EBE40CC51DB951C03815A930B6C240C022A81ABD1AB951C0218FE046CAC240C00D501A6A14B951C0F54883DBDAC240C0CF2D742502B951C0EDD808C4EBC240C03EE8D9ACFAB851C069E388B5F8C240C0336B2920EDB851C0C6C37B0E2CC340C001FA7DFFE6B851C07E6E68CA4EC340C0F969DC9BDFB851C0AAD72D0263C340C0FC53AA44D9B851C0EA7B0DC171C340C0DAAB8F87BEB851C0AD6C1FF296C340C08E739B70AFB851C0842A357BA0C340C0085740A19EB851C04D81CCCEA2C340C0265305A392B851C0268A90BA9DC340C060E63BF889B851C06D020CCB9FC340C01A34F44F70B851C09CDD5A26C3C340C03C855CA967B851C0766B990CC7C340C0CEDE196D55B851C0C5AA4198DBC340C0ECBDF8A23DB851C05CAD1397E3C340C0F81A82E332B851C0F27B9BFEECC340C0B2683A3B19B851C0E5F0492712C440C0F758FAD005B851C092B3B0A71DC440C05DFE43FAEDB751C0D106600322C440C05721E527D5B751C053CE177B2FC440C0F20A444FCAB751C076A4FACE2FC440C0439259BDC3B751C03E42CD902AC440C00A647616BDB751C08505F7031EC440C00874266DAAB751C0E33785950AC440C0BEA085048CB751C0E92807B309C440C0FBAF73D366B751C06E35EB8CEFC340C0BCEB6CC83FB751C07E384888F2C340C0EB1B98DC28B751C08F52094FE8C340C0E90E62670AB751C0AA7EA5F3E1C340C051BB5F05F8B651C09B00C3F2E7C340C0BEBC00FBE8B651C05E83BEF4F6C340C0D97A8670CCB651C0C8B3CBB73EC440C0E17F2BD9B1B651C019E6046D72C440C06E8786C5A8B651C0CAFD0E4581C440C06C97361C96B651C039F2406491C440C01BD9959691B651C04CE2AC889AC440C06B4606B98BB651C0A3CB9BC3B5C440C0068195438BB651C0A626C11BD2C440C0C3F2E7DB82B651C0F1F3DF83D7C440C0FBB2B45373B651C0BCC96FD1C9C440C0ADC1FBAA5CB651C07B4FE5B4A7C440C06B6116DA39B651C0546F0D6C95C440C0FF2268CC24B651C0C8444AB379C440C0FFAECF9CF5B551C0520E661360C440C0F0DC7BB8E4B551C0D384ED2763C440C0357C0BEBC6B551C07095271076C440C0C974E8F4BCB551C010255AF278C440C014D1AFAD9FB551C071C971A774C440C058AA0B7899B551C0FD6838656EC440C001DE02098AB551C09A3FA6B569C440C00229B16B7BB551C02F89B3226AC440C0DEC7D11C59B551C0AF05BD3786C440C09F573CF548B551C014CB2DAD86C440C04B3E761728B551C0224F92AE99C440C0747D1F0E12B551C06344A2D0B2C440C078B5DC9909B551C0E622BE13B3C440C0DFF94509FAB451C065C39ACAA2C440C05B96AFCBF0B451C02AC58EC6A1C440C073840CE4D9B451C0DBDC989EB0C440C0A1698995D1B451C0B587BD50C0C440C0817A336ABEB451C095D233BDC4C440C0B37DC85BAEB451C09C14E63DCEC440C0530438BD8BB451C01A36CAFACDC440C012F5824F73B451C0E7FEEA71DFC440C0FCFD62B664B451C039252026E1C440C0AE2990D959B451C0FDA19927D7C440C0F3E8465854B451C0F1D6F9B7CBC440C0AD872F1345B451C0CA1AF5108DC440C02FE1D05B3CB451C053B0C6D974C440C03D0E83F92BB451C00B62A06B5FC440C025AFCE3120B451C0056B9C4D47C440C0F92EA52E19B451C041F50F2219C440C085B4C6A013B451C02B1895D409C440C0E5D3635B06B451C0BD8BF7E3F6C340C05B79C9FFE4B351C025B37A87DBC340C0006F8104C5B351C0D6390664AFC340C02DCF83BBB3B351C0E4326E6AA0C340C0E04BE141B3B351C0ADF71BEDB8C340C0126C5CFFAEB351C054C90050C5C340C0D84AE82E89B351C0E4F736FDD9C340C043FE99417CB351C06744696FF0C340C0B727486C77B351C0D23AAA9A20C440C01616DC0F78B351C0B30A9B012EC440C088F4DBD781B351C0F3CB608C48C440C0051901158EB351C0B37E33315DC440C0C8B260E28FB351C0274D83A279C440C07B4963B48EB351C088484DBB98C440C0AD6C1FF296B351C03B191C25AFC440C033DDEBA4BEB351C017A06D35EBC440C0376F9C14E6B351C0B131AF230EC540C0D237691A14B451C0C32D1F4949C540C05439ED2939B451C02F17F19D98C540C0247D5A457FB351C08672A25D85C640C053B4722F30B351C0E485747808C740C050C422861DB351C069A8514832C740C0CD0182397AB251C04913EF004FC840C00685419946B251C0185A9D9CA1C840C0A33B889D29B251C03815A930B6C840C0D82B2CB81FB251C01FB935E9B6C840C0A5A487A1D5B151C096404AECDAC840C0FC6D4F90D8B151C0CCB56801DAC840C0CE1B278579B251C08CBCAC8905CA40C0F12E17F19DB251C0922232ACE2C940C0E4BCFF8F13B351C009E066F162C940C05111A7936CB351C01EC6A4BF97CA40C06E19709692B351C0ACFF73982FCB40C0726E13EE95B351C093E34EE960CB40C0C1AA7AF99DB351C05245F12A6BCB40C08143A852B3B351C0164CFC51D4CB40C0AAF3A8F8BFB351C06CEA3C2AFECB40C059DDEA39E9B351C03674B33F50CC40C0C2853C821BB451C045F30016F9CB40C0A0A52BD846B451C0DD0BCC0A45CC40C022A7AFE76BB451C031EA5A7B9FCC40C0499EEBFB70B551C06FD40AD3F7CA40C014E97E4E41B551C0E622BE13B3CA40C076E107E753B551C0560BEC3191CA40C062DA37F757B551C0AD3594DA8BCA40C04E0AF31E67B551C079909E2287CA40C037C478CDABB551C00A68226C78CA40C0FC8C0B0742B651C005A568E55ECA40C0790261A758B651C06CEA3C2AFEC940C01844A4A65DB651C0809A5AB6D6C940C0
22	Pedro Aguirre Cerda	0106000020E6100000010000000103000000010000001C000000EE43DE72F5AA51C07632384A5EC140C0B4C9E1934EAB51C0FD32182312C140C09013268C66AB51C00458E4D70FC140C08D2958E36CAB51C0E8DA17D00BC140C0E770ADF6B0AB51C042959A3DD0C040C05DBF60376CAC51C0603B18B14FC040C0062D246074AC51C021E868554BC040C00516C09481AC51C00133DFC14FC040C048A5D8D138AC51C08FFD2C9622BF40C0062E8F3523AC51C0A4FFE55AB4BE40C0BF47FDF50AAC51C0A7E7DD5850BE40C0D6E429ABE9AB51C039639813B4BD40C004CAA65CE1AB51C02FA3586E69BD40C0E7E44526E0AB51C0D2AB014A43BD40C0DFBF7971E2AB51C0CE6DC2BD32BD40C0E60297C79AAB51C0E84EB0FF3ABD40C0DA54DD239BAB51C05CAFE94141BD40C02F17F19D98AB51C01C28F04E3EBD40C0F6D37FD6FCAA51C0FE0E45813EBD40C0AEF36F97FDAA51C0AA9ECC3FFABC40C0B58D3F51D9AA51C01E166A4DF3BC40C01F662FDB4EAA51C06DE7FBA9F1BC40C0166C239EECA951C0C217265305BD40C0618C48145AAA51C032755776C1BE40C06BD8EF8975AA51C0F73AA92F4BBF40C0B4942C27A1AA51C01CCEFC6A0EC040C04B22FB20CBAA51C0B4E55C8AABC040C0EE43DE72F5AA51C07632384A5EC140C0
23	Peñalolén	0106000020E6100000010000000103000000010000009E000000D2FE0758ABA251C0D597A59D9AC140C0A92EE06586A351C095F3C5DE8BC140C0B876A22424A451C064CDC82077C140C0EB55647440A451C037363B527DC140C062821ABE85A451C0A724EB7074C140C00BD5CDC5DFA451C0E08096AE60C140C009FEB7921DA551C065FB90B75CC140C0BB9C121093A551C0E146CA1649C140C0520ABABDA4A551C05930F14751C140C0AE62F19BC2A551C0A96917D34CC140C05378D0ECBAA551C0946A9F8EC7C040C0BF0B5BB395A551C01F6ADB300AC040C067D5E76A2BA551C02B33A5F5B7BE40C0FB04508C2CA551C08CD7BCAAB3BE40C015E3FC4D28A551C0085740A19EBE40C056815A0C1EA551C0DAE4F04927BE40C070EB6E9EEAA451C0DB3521AD31BC40C0B4C876BE9FA451C0FD3383F8C0BA40C007B309302CA451C05BD3BCE314BB40C03D80457EFDA351C08D7E349C32BB40C08B19E1ED41A351C0556D37C137BB40C03B35971B0CA351C0745C8DEC4ABB40C0A01B9AB2D3A251C07FBF982D59BB40C0B66AD784B4A251C086AA984A3FBB40C019575C1C95A251C00821205F42BB40C0E7559DD502A251C0BA826DC493BB40C05F0839EFFFA151C038A4518193BB40C09DBCC804FCA151C0BB99D18F86BB40C0EE5D83BEF4A151C0EFCA2E185CBB40C0F0F96184F0A151C005DD5ED218BB40C04D2F3196E9A151C0D2C3D0EAE4BA40C038BD8BF7E3A151C0780AB952CFBA40C04A287D21E4A151C02A1C412AC5BA40C06A847EA65EA151C01C23D923D4BA40C0022A1C412AA151C06F66F4A3E1BA40C07A1D71C806A151C068757286E2BA40C02997C62FBCA051C004013274ECBA40C0D0D1AA9674A051C0C64FE3DEFCBA40C0179F02603CA051C0E030D12005BB40C0D5CBEF34999F51C0D8F4A0A014BB40C0A9F8BF232A9F51C0696E85B01ABB40C08FFD2C96229F51C0ABD1AB014ABB40C00CE8853B179F51C016F6B4C35FBB40C066F9BA0CFF9E51C0130F289B72BB40C0548B8862F29E51C08C497F2F85BB40C0828E56B5A49E51C09566F3380CBC40C0DA37F7578F9E51C0F27A30293EBC40C0ABB019E0829E51C03C6BB75D68BC40C036C82423679E51C079CA6ABA9EBC40C0E90AB6114F9E51C0E4D70FB1C1BC40C0DF8AC404359E51C007B47405DBBC40C0522635B4019E51C0AA471ADCD6BC40C067B96C74CE9D51C0AE9CBD33DABC40C075AF93FAB29D51C032005471E3BC40C094D920938C9D51C077DCF0BBE9BC40C0ED9FA701839D51C0A3906456EFBC40C02B6B9BE2719D51C02C9ACE4E06BD40C0A986FD9E589D51C0D55E44DB31BD40C0378B170B439D51C09241EE224CBD40C0C5758C2B2E9D51C0A56B26DF6CBD40C019E42EC2149D51C08AADA06989BD40C044882B67EF9C51C085E97B0DC1BD40C068075C57CC9C51C0A33CF372D8BD40C0B1DB6795999C51C03CA06CCA15BE40C0C6DFF604899C51C0008BFCFA21BE40C0E20511A9699C51C033FCA71B28BE40C0A20DC006449C51C045D5AF743EBE40C02E3C2F151B9C51C0F888981249BE40C0174850FC189C51C0CC423BA759BE40C00B9A9658199C51C02D5BEB8B84BE40C08A5759DB149C51C0E71C3C139ABE40C026A94C31079C51C0B7EF517FBDBE40C0AF78EA91069C51C00CC85EEFFEBE40C04BAC8C463E9C51C044A51133FBBE40C06BBB09BE699C51C036ACA92C0ABF40C0B3D2A414749C51C08736001B10BF40C0AC1BEF8E8C9C51C0E4DC26DC2BBF40C0548CF337A19C51C0D9B3E73235BF40C01DCC26C0B09C51C0D89C836742BF40C05EBEF561BD9C51C0A0A86C5853BF40C0AE7FD767CE9C51C01B7FA2B261BF40C008E8BE9CD99C51C0990E9D9E77BF40C0B894F3C5DE9C51C0626534F279BF40C08E3BA583F59C51C0471CB28174BF40C0F6F065A2089D51C0DBFD2AC077BF40C00B08AD872F9D51C0FBE6FEEA71BF40C0516C054D4B9D51C099D4D00660BF40C0661536035C9D51C0D498107349BF40C05C5A0D897B9D51C0DFC14F1C40BF40C0FAB836548C9D51C0151A886533BF40C021B07268919D51C0B4588AE42BBF40C0CD72D9E89C9D51C023D923D40CBF40C0952D9276A39D51C00F81238106BF40C00CCC0A45BA9D51C01E5036E50ABF40C0F98381E7DE9D51C0EFE2FDB8FDBE40C0823CBB7CEB9D51C0B401D88008BF40C05A626534F29D51C0A87004A914BF40C027F73B14059E51C0A110018750BF40C0A0FA07910C9E51C0AA0B789961BF40C09148DBF8139E51C0B972F6CE68BF40C01157CEDE199E51C082C98D226BBF40C09D9B36E3349E51C015713AC956BF40C0D5AF743E3C9E51C0F1660DDE57BF40C01EE1B4E0459E51C0691CEA7761BF40C04C8E3BA5839E51C0B9A6406667BF40C084BC1E4C8A9E51C0A0E238F06ABF40C0969526A5A09E51C0DA37F7578FBF40C07768588CBA9E51C094F947DFA4BF40C0D7C1C1DEC49E51C009C21550A8BF40C057EA5910CA9E51C0CBBF9657AEBF40C001A60C1CD09E51C0AF7C96E7C1BF40C0A1BAB9F8DB9E51C061FC34EECDBF40C09BE61DA7E89E51C02CF52C08E5BF40C054742497FF9E51C07B681F2BF8BF40C05D52B5DD049F51C04A99D4D006C040C027DD96C8059F51C07A8B87F71CC040C0580053060E9F51C0A06B5F402FC040C0484E266E159F51C0C171193735C040C0C74B3789419F51C0C03DCF9F36C040C0B64B1B0E4B9F51C016342DB132C040C0DCDAC2F3529F51C00EA14ACD1EC040C073F7393E5A9F51C00CE8853B17C040C012BEF737689F51C0D672672618C040C02B51F696729F51C04E2844C021C040C0C2A1B778789F51C02A1E17D522C040C0E10B93A9829F51C08FC6A17E17C040C03FAC376A859F51C0BEDC274701C040C06589CE328B9F51C08159A148F7BF40C07CB43863989F51C049F7730AF2BF40C0F321A81ABD9F51C0628731E9EFBF40C0E107E753C79F51C0BFD6A546E8BF40C0840CE4D9E59F51C0A9BF5E61C1BF40C0E3FDB8FDF29F51C05BD1E638B7BF40C0BBD573D2FB9F51C096CFF23CB8BF40C00B46257502A051C07C0BEBC6BBBF40C09CA5643909A051C0850662D9CCBF40C0EFCB99ED0AA051C0FA08FCE1E7BF40C01AE1ED4108A051C0D925AAB706C040C06A6B44300EA051C09A232BBF0CC040C0FF08C38025A051C0C47C7901F6BF40C0A62897C62FA051C006D49B51F3BF40C0056B9C4D47A051C058C6866EF6BF40C0158E209562A051C03C32569BFFBF40C0EE5EEE93A3A051C063B48EAA26C040C0FC5069C4CCA051C02BA391CF2BC040C06DE7FBA9F1A051C04CFA7B293CC040C0240D6E6B0BA151C0083BC5AA41C040C0ADDF4C4C17A151C0A81B28F04EC040C0FF3C0D1824A151C0A872DA5372C040C0DA38622D3EA151C0997FF44D9AC040C01D041DAD6AA151C004763579CAC040C0711DE38A8BA151C009C4EBFA05C140C01A8BA6B393A151C022718FA50FC140C058FE7C5BB0A151C03ACD02ED0EC140C0A0353FFED2A151C0161406651AC140C0AA0B789961A251C0AF7D01BD70C140C0E4DBBB067DA251C0AD4F39268BC140C0D2FE0758ABA251C0D597A59D9AC140C0
31	San Joaquín	0106000020E6100000010000000103000000010000001900000067F3380CE6A751C04D4A41B797BC40C0A43330F2B2A751C0E3A59BC420BE40C0F5BA4560ACA751C09085E81038BE40C0FB3DB14E95A751C090F9804067BE40C0FDDD3B6A4CA751C0B37C5D86FFC040C066DB696B44A751C0E36E10AD15C140C0651C23D923A751C0AB22DC6454C140C008CA6DFB1EA751C090F5D4EAABC140C012A1116C5CA751C072A8DF85ADC140C02BFC19DEACA751C063B5F97FD5C140C0709692E524A851C01381EA1F44C240C0C38366D7BDA851C07FC2D9AD65C240C09450FA42C8A851C03C33C170AEC140C0C9FFE4EFDEA851C0321D3A3DEFC040C03337DF88EEA851C07B698A00A7BF40C09296CADB11A951C0640795B88EBD40C0FBB0DEA815A951C08A0629780ABD40C0EE940ED6FFA851C0C217265305BD40C050DF32A7CBA851C0CA6ABA9EE8BC40C00F48C2BE9DA851C0145CACA8C1BC40C07C7BD7A02FA851C08200193A76BC40C055F99E9108A851C07D03931B45BC40C02DB1321AF9A751C05DC30C8D27BC40C0C5E40D30F3A751C00DA7CCCD37BC40C067F3380CE6A751C04D4A41B797BC40C0
25	Pudahuel	0106000020E610000001000000010300000001000000400100008388D4B48BB251C0177FDB1324AE40C0B9FB1C1F2DB251C06FF25B74B2AE40C06DE4BA29E5B151C06519E25817AF40C0D733846396B151C0882EA86F99AF40C04C1AA37554B151C0E44EE960FDAF40C03FC7478B33B151C0B5A679C729B040C0D71533C2DBB051C028D2FD9C82B040C0F25CDF8783B051C08E3EE60302B140C0CF4C309C6BB051C0F06DFAB31FB140C0725303CDE7B051C0B5C4CA68E4B140C08011346612B251C04CDE0033DFB340C072158BDF14B251C0841266DAFEB340C0287CB60E0EB251C08E5A61FA5EB540C00B60CAC001B251C0FBC9181F66B540C04F1F813FFCB151C0BC934F8F6DB540C0E2C96E66F4B151C07098689082B540C01D91EF52EAB151C0F31E679AB0B540C0C2DA183BE1B151C03CA1D79FC4B540C058552FBFD3B151C053B29C84D2B540C0F8FBC56CC9B151C0782AE09EE7B540C0DBF97E6ABCB151C02191B6F127B640C01C7E37DDB2B151C0969350FA42B640C0A67EDE54A4B151C0632827DA55B640C005DCF3FC69B151C04FAC53E57BB640C0E9EDCF4543B151C065389ECF80B640C0F25D4A5D32B151C02BDCF29194B640C08CDCD3D51DB151C082A8FB00A4B640C006F7031E18B151C0954737C2A2B640C0861C5BCF10B151C0D44334BA83B640C0A8E507AEF2B051C0EE5EEE93A3B640C0A0353FFED2B051C04548DDCEBEB640C0F085C954C1B051C0213EB0E3BFB640C0520ABABDA4B051C0A297512CB7B640C05BEF37DA71B051C0FE7E315BB2B640C078B471C45AB051C06765FB90B7B640C00B28D4D347B051C081CB63CDC8B640C0459BE3DC26B051C0894160E5D0B640C0494BE5ED08B051C0CE8B135FEDB640C04B5645B8C9AF51C07E8CB96B09B740C0E8F692C668AF51C0744694F606B740C0A0E238F06AAF51C09626A5A0DBB740C0BE2F2E5569AF51C09626A5A0DBB740C09DF529C764AF51C02D211FF46CB840C0E5D5390664AF51C027A3CA30EEB840C0310BED9C66AF51C08A3A730F09B940C01DCA501553AF51C00EA48B4D2BB940C0505260014CAF51C0691A14CD03BA40C03944DC9C4AAF51C0015130630ABA40C0CCB22781CDAE51C00C3F389F3ABA40C049861C5BCFAE51C05875560BECBB40C07940D9942BAF51C0677DCA3159BC40C04CC3F01131AF51C0A12B11A8FEBB40C07DCC07043AAF51C0465B9544F6BB40C0486FB88FDCB051C059198D7C5EBB40C0EE5D83BEF4B051C0342E1C08C9BA40C051BCCADAA6B151C06FD575A8A6BA40C040A54A94BDB151C080B9162D40BB40C01172DEFFC7B151C080B9162D40BB40C00072C284D1B151C0DCF126BF45BB40C0CB4DD4D2DCB151C05A47551344BB40C065C22FF5F3B151C0C6E061DA37BB40C0C85C19541BB251C001DF6DDE38BB40C0EA3F6B7EFCB251C0685E0EBBEFBA40C05471E316F3B251C088122D793CBB40C0925CFE43FAB251C0D9D0CDFE40BB40C02C499EEBFBB251C034D593F947BB40C05F7B664980B351C0EE5C18E945BB40C0BCCD1B2785B351C0D009A1832EBB40C0FDF675E09CB351C07616BD5301BB40C09012BBB6B7B351C0EEE87FB916BB40C0A60C1CD0D2B351C05018946934BB40C051C1E10511B451C0207C28D192BB40C0B3075A8121B451C05D50DF32A7BB40C0395E81E849B451C094331477BCBB40C0249A40118BB451C0B98E71C5C5BB40C017D4B7CCE9B451C04DD87E32C6BB40C08602B68311B551C0DB8827BB99BB40C0A2D3F36E2CB551C08D08C6C1A5BB40C09F71E14048B551C0CBF3E0EEACBB40C08BC1C3B46FB551C0D252793BC2BB40C0560E2DB29DB551C029CE5147C7BB40C0FE9B1727BEB551C0EAAEEC82C1BB40C0CCB22781CDB551C0484F9143C4BB40C0F818AC38D5B551C01BB80375CABB40C05B5F24B4E5B551C0881057CEDEBB40C01C5DA5BBEBB551C09E0AB8E7F9BB40C07A34D593F9B551C0FF2268CC24BC40C00B60CAC001B651C027F6D03E56BC40C0D177B7B244B651C03DD175E107BD40C0EE76BD3445B651C0261DE56036BD40C0392A37514BB651C0A3957B8159BD40C083C30B2252B651C01A170E8464BD40C05342B0AA5EB651C09E7AA4C16DBD40C0D1EAE40CC5B651C0CF328B506CBD40C01973D712F2B651C025AE635C71BD40C023D923D40CB751C0DAACFA5C6DBD40C04E7CB5A338B751C09CA4F9635ABD40C02E3718EAB0B751C0B071FDBB3EBD40C0F224E99AC9B751C049A297512CBD40C0433D7D04FEB751C05837DE1D19BD40C074CE4F711CB851C0DFFC868906BD40C0AB97DF6932B851C0D5EAABAB02BD40C0C0779B374EB851C03123BC3D08BD40C0EDBC8DCD8EB851C03333333333BD40C0DBC2F352B1B851C0BFBB95253ABD40C07DCA3159DCB851C04FB0FF3A37BD40C0C74CA25EF0B851C02330D63730BD40C0CB2C42B115B951C088F546AD30BD40C041834D9D47B951C015376E313FBD40C079B29B19FDB951C06C425A63D0BD40C085EE92382BBA51C04CAAB69BE0BD40C045D8F0F44ABA51C0DFA815A6EFBD40C07FD93D7958BA51C074435376FABD40C026C5C72764BA51C030A182C30BBE40C04850FC1873BA51C01AA6B6D441BE40C0543541D47DBA51C0B7B6F0BC54BE40C02096CD1C92BA51C01FBAA0BE65BE40C00DC68844A1BA51C03F8C101E6DBE40C0904946CEC2BA51C02B85402E71BE40C0C8EBC1A4F8BA51C0598AE42B81BE40C0F6ED2422FCBA51C00A2E56D460BE40C0A7B393C151BB51C061376C5B94BD40C08655BC9179BB51C013F3ACA415BD40C0FDBCA94885BB51C0A69A594B01BD40C0F452B131AFBB51C0417E3672DDBC40C065E3C116BBBB51C026016A6AD9BC40C0E7FBA9F1D2BB51C03E5DDDB1D8BC40C0B5C4CA68E4BB51C06E32AA0CE3BC40C027A3CA30EEBB51C0DE718A8EE4BC40C04F1F813FFCBB51C0F2785A7EE0BC40C0999EB0C403BC51C0C13BF9F4D8BC40C0FFE89B340DBC51C082E2C798BBBC40C0CB2C42B115BC51C00E315EF3AABC40C0068200193ABC51C00C21E7FD7FBC40C0F6CFD38041BC51C0386744696FBC40C0B952CF8250BC51C0E1CE85915EBC40C054AD855968BC51C0661536035CBC40C0E6E5B0FB8EBC51C0DE567A6D36BC40C01ADCD6169EBC51C08ECC237F30BC40C00DE36E10ADBC51C0E08442041CBC40C0FD304278B4BC51C03C4F3C670BBC40C0AE2B6684B7BC51C0E6EAC726F9BB40C0BABF7ADCB7BC51C0C09657AEB7BB40C003081F4AB4BC51C0758F6CAE9ABB40C027F8A6E9B3BC51C033E197FA79BB40C083161230BABC51C044DE72F563BB40C088D9CBB6D3BC51C0A20A7F8637BB40C0CD0358E4D7BC51C0035E66D828BB40C03A083A5AD5BC51C0912BF52C08BB40C061DF4E22C2BC51C0C6BE64E3C1BA40C0D386C3D2C0BC51C04EB857E6ADBA40C085CFD6C1C1BC51C0B4942C27A1BA40C0BDE3141DC9BC51C0F415A4198BBA40C051F9D7F2CABC51C0C3B645990DBA40C00BD28C45D3BC51C02EAEF199ECB940C0DE57E542E5BC51C0598638D6C5B940C047E350BF0BBD51C00820B58993B940C07D5BB05417BD51C095B9F94674B940C06806F1811DBD51C0F7578FFB56B940C08A743FA720BD51C09E077767EDB840C09DF6949C13BD51C037397CD289B840C0DEE522BE13BD51C05951836918B840C08D0DDDEC0FBD51C0AF5E454607B840C0BF47FDF50ABD51C037DDB243FCB740C0129F3BC1FEBC51C0E9BAF083F3B740C0CF9F36AAD3BC51C0C91CCBBBEAB740C00919C8B3CBBC51C0390B7BDAE1B740C0CAC51858C7BC51C02C0C91D3D7B740C0F6285C8FC2BC51C0FE47A643A7B740C0D235936FB6BC51C01477BCC96FB740C0F9DB9E20B1BC51C048A8195245B740C08177F2E9B1BC51C0B69E211CB3B640C09413ED2AA4BC51C0B682A62556B640C062BCE6559DBC51C08CD9925511B640C038F581E49DBC51C0C619C39CA0B540C000ADF9F197BC51C018CC5F2173B540C0D6FF39CC97BC51C019E3C3EC65B540C0D47D00529BBC51C05A8121AB5BB540C03B191C25AFBC51C01F662FDB4EB540C0EEB25F77BABC51C0B62E35423FB540C0BE9F1A2FDDBC51C06DCA15DEE5B440C085402E71E4BC51C0E3A9471ADCB440C02BBEA1F0D9BC51C04F0306499FB440C004ADC090D5BC51C008E3A7716FB440C0A75A0BB3D0BC51C03A950C0055B440C08A8F4FC8CEBC51C06AC2F69331B440C0B16CE690D4BC51C0E8D84125AEB340C0FB1F60ADDABC51C0616BB6F292B340C02D7AA702EEBC51C00D350A4966B340C0378C82E0F1BC51C0EB1ED95C35B340C04B9352D0EDBC51C0F06DFAB31FB340C06AC020E9D3BC51C0C328081EDFB240C0A6F27684D3BC51C0DB166536C8B240C0D07F0F5EBBBC51C0A054FB743CB240C07E8D2441B8BC51C0946C753925B240C0B39AAE27BABC51C03D49BA66F2B140C0B115342DB1BC51C09FAD8383BDB140C022895E46B1BC51C0D11F9A7972B140C096B20C71ACBC51C0D95BCAF962B140C0C6FCDCD094BC51C031B43A3943B140C0862172FA7ABC51C013D6C6D809B140C085B69C4B71BC51C0E292E34EE9B040C0971E4DF564BC51C03A083A5AD5B040C03F355EBA49BC51C0C6BE64E3C1B040C046B5882826BC51C04AB4E4F1B4B040C0492BBEA1F0BB51C0D4601A868FB040C0AD1402B9C4BB51C02D27A1F485B040C017467A51BBBB51C0FBE93F6B7EB040C0FA264D83A2BB51C0938FDD054AB040C0FF5E0A0F9ABB51C0A20DC00644B040C0D7135D177EBB51C08AE5965643B040C09755D80C70BB51C0ABCE6A813DB040C07D09151C5EBB51C0D4F36E2C28B040C0A514747B49BB51C033DFC14F1CB040C06E179AEB34BB51C00A80F10C1AB040C00A664CC11ABB51C0DAAA24B20FB040C0BC5D2F4D11BB51C04644317903B040C02DE8BD3104BB51C0662D05A4FDAF40C0ADA23F34F3BA51C0FF91E9D0E9AF40C0912C6002B7BA51C084640113B8AF40C06B662D05A4BA51C0A67B9DD497AF40C059F8FA5A97BA51C01477BCC96FAF40C0D57ABFD18EBA51C0AF94658863AF40C042B0AA5E7EBA51C0DA722EC555AF40C0A585CB2A6CBA51C0D06053E751AF40C01F4C8A8F4FBA51C0435376FA41AF40C0083BC5AA41BA51C0C16ED8B628AF40C077DB85E63ABA51C02313F06B24AF40C08A9125732CBA51C0890CAB7823AF40C0F775E09C11BA51C0091B9E5E29AF40C062670A9DD7B951C039B5334C6DAF40C0240ED940BAB951C0C6C210397DAF40C041BCAE5FB0B951C07A185A9D9CAF40C03D47E4BB94B951C030F31DFCC4AF40C0DDCD531D72B951C0EEEC2B0FD2AF40C0B7B6F0BC54B951C00953944BE3AF40C08B19E1ED41B951C045F30016F9AF40C0C11DA8531EB951C075E5B33C0FB040C05B96AFCBF0B851C0B0928FDD05B040C04852D2C3D0B851C07460394206B040C03F1D8F19A8B851C0F2D24D6210B040C0D619DF1797B851C0F2237EC51AB040C03546EBA86AB851C05F5FEB5223B040C0AA9D616A4BB851C06F1118EB1BB040C0A03715A930B851C02F6D382C0DB040C047CCECF318B851C0BC067DE9EDAF40C0F78F85E810B851C06281AFE8D6AF40C0ADDC0BCC0AB851C036CD3B4ED1AF40C0FFB1101D02B851C019E8DA17D0AF40C0AC3AAB05F6B751C0ACFD9DEDD1AF40C091B75CFDD8B751C070EEAF1EF7AF40C05ED89AADBCB751C0A56950340FB040C0FB3A70CE88B751C0F5F3A62215B040C0ED45B41D53B751C0679B1BD313B040C04D486B0C3AB751C08FC6A17E17B040C047C9AB730CB751C0390A100533B040C0C66AF3FFAAB651C0D3DB9F8B86B040C0DF8C9AAF92B651C0A81ABD1AA0B040C01633C2DB83B651C09B728577B9B040C0707B82C476B651C0F372D87DC7B040C0B1A888D349B651C0D00A0C59DDB040C0069FE6E445B651C08D62B9A5D5B040C0FFEBDCB419B651C0AAD216D7F8B040C084F57F0EF3B551C0931E865627B140C0E525FF93BFB551C0786000E143B140C0DFFDF15EB5B551C048C5FF1D51B140C01F4B1FBAA0B551C02A8F6E8445B140C034A0DE8C9AB551C01EC4CE143AB140C0D6E5948098B551C0D3BCE3141DB140C010B056ED9AB551C036785F950BB140C09ACDE33098B551C019761893FEB040C0B613252191B551C00DDFC2BAF1B040C01900AAB871B551C0CB811E6ADBB040C00420EEEA55B551C0062FFA0AD2B040C09DBB5D2F4DB551C0AA2A3410CBB040C0BD70E7C248B551C0CDAFE600C1B040C073DA53724EB551C0C1AA7AF99DB040C04F04711E4EB551C0371C96067EB040C05B61FA5E43B551C06058FE7C5BB040C047E9D2BF24B551C06F9C14E63DB040C04EF1B8A816B551C02882380F27B040C03E3C4B9011B551C0710514EAE9AF40C073124A5F08B551C03E26529ACDAF40C08028983105B551C09DF4BEF1B5AF40C045D95BCAF9B451C09B012EC896AF40C082700514EAB451C0CFA0A17F82AF40C00F441669E2B451C066868DB27EAF40C0946DE00ED4B451C018B5FB5580AF40C0F52B9D0FCFB451C0554FE61F7DAF40C0A587A1D5C9B451C06C5A290472AF40C018B14F00C5B451C0E90DF7915BAF40C0581B6327BCB451C0DFDE35E84BAF40C0E5EE737CB4B451C09D64ABCB29AF40C027DBC01DA8B451C083BEF4F6E7AE40C0BC581822A7B451C082397AFCDEAE40C0C79E3D97A9B451C042959A3DD0AE40C029266F8099B451C0E2B034F0A3AE40C0C3F5285C8FB451C0569DD5027BAE40C06DE2E47E87B451C00A4B3CA06CAE40C028B517D176B451C02F89B3226AAE40C0228D0A9C6CB451C0D95E0B7A6FAE40C02AE3DF675CB451C004711E4E60AE40C00A11700855B451C0295E656D53AE40C0D3F6AFAC34B451C0E2C8039145AE40C07380608E1EB451C0A8A78FC01FAE40C0BDA8DDAF02B451C00D501A6A14AE40C0AC0320EEEAB351C0B39602D2FEAD40C0DCBB067DE9B351C0BDE3141DC9AD40C0E7FBA9F1D2B351C0B22FD978B0AD40C0BCC96FD1C9B351C0F12BD67091AD40C05A9D9CA1B8B351C05396218E75AD40C09430D3F6AFB351C06493FC885FAD40C021EA3E00A9B351C027A25F5B3FAD40C0F702B34291B351C008E753C72AAD40C03D27BD6F7CB351C0354415FE0CAD40C0B16A10E676B351C08E3EE60302AD40C0622EA9DA6EB351C03604C765DCAC40C0800D881057B351C04D327216F6AC40C0DDD1FF722DB351C0D5928E7230AD40C08388D4B48BB251C0177FDB1324AE40C0
26	Quilicura	0106000020E6100000010000000103000000010000008A000000EB1D6E8786AC51C06FBDA60705B140C0AD4F39268BAC51C0D74CBED9E6B040C0DBA50D87A5AC51C0F86F5E9CF8B040C05167EE21E1AC51C00F81238106B140C011001C7BF6AC51C020B8CA1308B140C040A4DFBE0EAD51C044DFDDCA12B140C011A8FE4124AD51C070B0373124B140C0BBB4E1B034AD51C0AEF204C24EB140C03EB324404DAD51C09F1C058882B140C08E3D7B2E53AD51C09AEAC9FCA3B140C08B87F71C58AD51C0AC72A1F2AFB140C0CB11329067AD51C02FBFD364C6B140C0F22895F084AD51C09E44847F11B240C052103CBEBDAD51C0252191B6F1B140C03FABCC94D6AD51C06CCD565EF2B140C0488C9E5BE8AD51C0172829B000B240C00B9755D80CAE51C07F315BB22AB240C05DA9674128AE51C094DA8B683BB240C08C6A11514CAE51C02A58E36C3AB240C0C66B5ED559AE51C071E7C2482FB240C029CC7B9C69AE51C0663387A416B240C0CAFACDC474AE51C06937FA980FB240C0739F1C0588AE51C02123A0C211B240C063D34A2190AE51C0048F6FEF1AB240C0DF8C9AAF92AE51C044334FAE29B240C086A92D7590AE51C011C8258E3CB240C0616BB6F292AE51C0A7CAF78C44B240C05F9B8D9598AE51C05308E41247B240C014EB54F99EAE51C0E2C8039145B240C0A0A70183A4AE51C0F83768AF3EB240C0B1FB8EE1B1AE51C02FA704C424B240C0A0FB7266BBAE51C016FA60191BB240C05AD76839D0AE51C01171732A19B240C073840CE4D9AE51C008E412471EB240C0616D8C9DF0AE51C0541F48DE39B240C09FC9FE791AAF51C062A3ACDF4CB240C00801F9122AAF51C0EBAC16D863B240C08DEC4ACB48AF51C0C39FE1CD1AB240C09E4319AA62AF51C0363B527DE7B140C0541EDD088BAF51C08066101FD8B140C03C122F4FE7AF51C04147AB5AD2B140C049145AD6FDAF51C0C3D4963AC8B140C0116E32AA0CB051C0BEDD921CB0B140C0C11A67D311B051C0E964A9F57EB140C01B800D8810B051C030BABC395CB140C04C55DAE21AB051C0FBAC32535AB140C02BC3B81B44B051C04FCDE50643B140C0F19D98F562B051C0E41071732AB140C0F25CDF8783B051C08E3EE60302B140C0D71533C2DBB051C028D2FD9C82B040C03FC7478B33B151C0B5A679C729B040C04C1AA37554B151C0E44EE960FDAF40C0D733846396B151C0882EA86F99AF40C06DE4BA29E5B151C06519E25817AF40C0B9FB1C1F2DB251C06FF25B74B2AE40C0DDD1FF722DB351C0D5928E7230AD40C0800D881057B351C04D327216F6AC40C0622EA9DA6EB351C03604C765DCAC40C059164CFC51B351C07C60C77F81AC40C06380441328B351C0A51133FB3CAC40C06D8FDE701FB351C06AA510C825AC40C0520FD1E80EB351C09D8026C286AB40C0C24EB16A10B351C01DCA501553AB40C0E7AA798EC8B251C04D9EB29AAEAB40C09CA5643909B151C0725303CDE7AA40C05B28999CDAAE51C02504ABEAE5A940C0D656EC2FBBAE51C05303CDE7DCA940C0D733846396AE51C06C257497C4A940C0E38DCC237FAE51C0DECCE847C3A940C02F50526001AE51C05F7EA7C98CA940C0C90567F0F7AD51C085984BAAB6A940C0BD8DCD8E54AD51C0083E062B4EA940C08192020B60AD51C0CE33F6251BA940C0117008556AAD51C06E6C76A4FAA840C0471FF30181AD51C083A10E2BDCA840C0C9E369F981AD51C07A8F334DD8A840C03750E09D7CAD51C0DB334B02D4A840C040BD19355FAD51C05AF10D85CFA840C01958C7F143AD51C0062FFA0AD2A840C0569BFF571DAD51C0069D103AE8A840C04278B471C4AC51C00FB56D1805A940C07D224F92AEAC51C0A27F828B15A940C0D190F12895AC51C0611BF16437A940C0FC54151A88AC51C0397B67B455A940C06C770FD07DAC51C019E3C3EC65A940C071AFCC5B75AC51C092CCEA1D6EA940C03ACC971760AC51C0103FFF3D78A940C0B0743E3C4BAC51C098A608707AA940C09C19FD6838AC51C05AF5B9DA8AA940C09A7ADD2230AC51C00305DEC9A7A940C00D8AE6012CAC51C048A643A7E7A940C06E14596B28AC51C01AC40776FCA940C049B9FB1C1FAC51C0EC1516DC0FAA40C0C80BE9F010AC51C0776A2E3718AA40C0747ADE8D05AC51C0CAC4AD8218AA40C06CD097DEFEAB51C0D80E46EC13AA40C066F6798CF2AB51C0DD9733DB15AA40C056BC9179E4AB51C03FAA61BF27AA40C03F912749D7AB51C0DB3521AD31AA40C01EA5129ED0AB51C0DB696B4430AA40C0583849F3C7AB51C0F4A8F8BF23AA40C0A3CEDC43C2AB51C00514EAE923AA40C0EE98BA2BBBAB51C0CF87670932AA40C057B08D78B2AB51C02C280CCA34AA40C0EFE3688EACAB51C05359147651AA40C0A5164A26A7AB51C00E32C9C859AA40C0C90391459AAB51C0EE7C3F355EAA40C0DFA9807B9EAB51C0063065E080AA40C006B8205B96AB51C09E25C808A8AA40C06728EE7893AB51C0B3B794F3C5AA40C017EFC7ED97AB51C086C8E9EBF9AA40C0BB99D18F86AB51C0D6E3BED53AAB40C024809BC58BAB51C09C53C90050AB40C0DFE00B93A9AB51C07638BA4A77AB40C0ADDD76A1B9AB51C02BD9B11188AB40C090696D1ADBAB51C08DB7955E9BAB40C07429AE2AFBAB51C0077DE9EDCFAB40C08E588B4F01AC51C073D53C47E4AB40C0CDAB3AAB05AC51C0826F9A3E3BAC40C003249A4011AC51C0A164726A67AC40C02C836A8313AC51C0C153C8957AAC40C02A3BFDA02EAC51C016DBA4A2B1AC40C0E19A3BFA5FAC51C08881AE7D01AD40C0B66801DA56AC51C049A297512CAD40C0DFC4909C4CAC51C0CE380D5185AD40C0A8A78FC01FAC51C0E597C11891AE40C03F8D7BF31BAC51C01B9E5E29CBAE40C015AC71361DAC51C0E6CAA0DAE0AE40C0350C1F1153AC51C01041D5E8D5AE40C0E4BA29E5B5AC51C0DAFF006BD5AE40C0653733FAD1AC51C08EE733A0DEAE40C06D533C2EAAAC51C05051F52B9DAF40C064247B849AAC51C0EB1C03B2D7AF40C0D384ED2763AC51C04E4354E1CFB040C005F9D9C875AC51C0E99AC937DBB040C04C6E14596BAC51C0F05014E813B140C0B187F6B182AC51C01FF296AB1FB140C0EB1D6E8786AC51C06FBDA60705B140C0
32	San Miguel	0106000020E610000001000000010300000001000000120000000473F4F8BDA851C04F3E3DB665C240C0A453573ECBA851C0B3CF639467C240C05116BEBED6A851C03E07962364C240C08CDCD3D51DAA51C0390B7BDAE1C140C08E3BA583F5AA51C0F910548D5EC140C04B22FB20CBAA51C0B4E55C8AABC040C0B4942C27A1AA51C01CCEFC6A0EC040C06BD8EF8975AA51C0F73AA92F4BBF40C0618C48145AAA51C032755776C1BE40C0166C239EECA951C0C217265305BD40C08BE07F2BD9A951C0789B374E0ABD40C0D9092FC1A9A951C041F2CEA10CBD40C0FBB0DEA815A951C08A0629780ABD40C09296CADB11A951C0640795B88EBD40C03337DF88EEA851C07B698A00A7BF40C0C9FFE4EFDEA851C0321D3A3DEFC040C09450FA42C8A851C03C33C170AEC140C00473F4F8BDA851C04F3E3DB665C240C0
29	Renca	0106000020E61000000100000001030000000100000076000000E12879758EAC51C0B9FFC874E8B040C0AD4F39268BAC51C0D74CBED9E6B040C0B187F6B182AC51C01FF296AB1FB140C04C6E14596BAC51C0F05014E813B140C005F9D9C875AC51C0E99AC937DBB040C0D384ED2763AC51C04E4354E1CFB040C0C85F5AD427AC51C0683EE76ED7B140C0492EFF21FDAB51C05AA148F773B240C024F1F274AEAB51C065355D4F74B340C02EAC1BEF8EAB51C0A91611C5E4B340C0B56E83DA6FAB51C0B14D2A1A6BB540C012A452EC68AB51C0C173EFE192B540C081785DBF60AB51C0DD5ED218ADB540C02DCDAD1056AB51C0BAF605F4C2B540C0F67B629D2AAB51C0B51B7DCC07B640C08A03E8F7FDAA51C00A68226C78B640C065A88AA9F4AA51C06859F78F85B640C069FD2D01F8AA51C07120240B98B640C0EC4CA1F31AAB51C0EDD3F19881B640C0C972124A5FAB51C0A5DDE8633EB640C09CC0745AB7AB51C0662D05A4FDB540C0149337C0CCAB51C066BFEE74E7B540C04E9D47C5FFAB51C008944DB9C2B540C0077C7E1821AC51C0AD8905BEA2B540C07C98BD6C3BAC51C07689EAAD81B540C00858AB764DAC51C09F7422C154B540C0E9279CDD5AAC51C059880E8123B540C04F5B238271AC51C080D767CEFAB440C0AA4885B185AC51C0064CE0D6DDB440C0645B069CA5AC51C047B071FDBBB440C089EDEE01BAAC51C0FE4465C39AB440C024624A24D1AC51C088DA368C82B440C054742497FFAC51C0475A2A6F47B440C0102043C70EAD51C09642209738B440C01E705D3123AD51C0F52D73BA2CB440C03DD68C0C72AD51C00EBE30992AB440C07C9A931799AD51C06F7F2E1A32B440C0A8E2C62DE6AD51C041118B1876B440C0A71FD4450AAE51C08A7615527EB440C06F48A30227AE51C028EFE3688EB440C0E3FC4D2844AE51C09B559FABADB440C0DA0418963FAE51C02C67EF8CB6B440C01C7920B248AE51C0EBC891CEC0B440C0C5E2378595AE51C06E6C76A4FAB440C093DFA293A5AE51C02828452BF7B440C0AB5B3D27BDAE51C01D740987DEB440C0A33CF372D8AE51C028D192C7D3B440C0C43E011423AF51C0FA97A432C5B440C08B70935165AF51C0B308C556D0B440C0C90391459AAF51C08D45D3D9C9B440C00BD5CDC5DFAF51C074B515FBCBB440C018B325AB22B051C0F085C954C1B440C0B9895A9A5BB051C03CA41820D1B440C06E6AA0F99CB051C0E107E753C7B440C0BCAFCA85CAB051C077A22424D2B440C0E561A1D634B151C04AB3791C06B540C0F015DD7A4DB151C0562DE92807B540C09AEB34D252B151C051D845D103B540C01F86562767B151C0FD32182312B540C09198A0866FB151C076FF58880EB540C0EC34D25279B151C02AE109BDFEB440C0B01F628385B151C06FA0C03BF9B440C0098B8A389DB151C0F17EDC7EF9B440C020ED7F80B5B151C04354E1CFF0B440C0706072A3C8B151C0DA56B3CEF8B440C0D4B9A29410B251C01825E82FF4B440C072158BDF14B251C0841266DAFEB340C08011346612B251C04CDE0033DFB340C0725303CDE7B051C0B5C4CA68E4B140C0CF4C309C6BB051C0F06DFAB31FB140C0F19D98F562B051C0E41071732AB140C02BC3B81B44B051C04FCDE50643B140C04C55DAE21AB051C0FBAC32535AB140C01B800D8810B051C030BABC395CB140C0C11A67D311B051C0E964A9F57EB140C0116E32AA0CB051C0BEDD921CB0B140C049145AD6FDAF51C0C3D4963AC8B140C03C122F4FE7AF51C04147AB5AD2B140C0541EDD088BAF51C08066101FD8B140C09E4319AA62AF51C0363B527DE7B140C08DEC4ACB48AF51C0C39FE1CD1AB240C00801F9122AAF51C0EBAC16D863B240C09FC9FE791AAF51C062A3ACDF4CB240C0616D8C9DF0AE51C0541F48DE39B240C073840CE4D9AE51C008E412471EB240C05AD76839D0AE51C01171732A19B240C0A0FB7266BBAE51C016FA60191BB240C0B1FB8EE1B1AE51C02FA704C424B240C0A0A70183A4AE51C0F83768AF3EB240C014EB54F99EAE51C0E2C8039145B240C05F9B8D9598AE51C05308E41247B240C0616BB6F292AE51C0A7CAF78C44B240C086A92D7590AE51C011C8258E3CB240C0DF8C9AAF92AE51C044334FAE29B240C063D34A2190AE51C0048F6FEF1AB240C0739F1C0588AE51C02123A0C211B240C0CAFACDC474AE51C06937FA980FB240C029CC7B9C69AE51C0663387A416B240C0C66B5ED559AE51C071E7C2482FB240C08C6A11514CAE51C02A58E36C3AB240C0054EB6813BAE51C0EDF1423A3CB240C05DA9674128AE51C094DA8B683BB240C00B9755D80CAE51C07F315BB22AB240C0488C9E5BE8AD51C0172829B000B240C03FABCC94D6AD51C06CCD565EF2B140C052103CBEBDAD51C0252191B6F1B140C0F22895F084AD51C09E44847F11B240C0CB11329067AD51C02FBFD364C6B140C08B87F71C58AD51C0AC72A1F2AFB140C08E3D7B2E53AD51C09AEAC9FCA3B140C03EB324404DAD51C09F1C058882B140C0BBB4E1B034AD51C0AEF204C24EB140C011A8FE4124AD51C070B0373124B140C07E8CB96B09AD51C0EC2FBB270FB140C011001C7BF6AC51C020B8CA1308B140C05167EE21E1AC51C00F81238106B140C0DBA50D87A5AC51C0F86F5E9CF8B040C0E12879758EAC51C0B9FFC874E8B040C0
30	San Bernardo	0106000020E61000000100000001030000000100000067010000B323D5777EAF51C00839EFFFE3D440C00377A04E79AF51C0A33F34F3E4D440C026E2ADF36FAF51C0B84082E2C7D440C03049658A39AF51C03F1F65C405D440C085D1AC6C1FAF51C0C1745AB741D340C0CB129D6516AF51C07CB60E0EF6D240C0DF196D5512AF51C016F88A6EBDD240C0732F302B14AF51C0A45016BEBED240C03D2828452BAF51C033A31F0DA7D240C09AB1683A3BAF51C029232E008DD240C0AF7AC03C64AF51C090DD054A0AD240C09E60FF756EAF51C0EF54C03DCFD140C0C0081A3389AF51C0670B08AD87D140C028EFE3688EAF51C071E316F373D140C040170D198FAF51C04C6BD3D85ED140C040683D7C99AF51C02060ADDA35D140C0849B8C2AC3AF51C0350A4966F5D040C028BA2EFCE0AF51C0DB8B683BA6D040C03D601E32E5AF51C01363997E89D040C010C99063EBAF51C01EC022BF7ED040C066F9BA0CFFAF51C026C808A870D040C0637D03931BB051C076FBAC3253D040C0CDE847C329B051C08DB5BFB33DD040C0E7340BB43BB051C03C8386FE09D040C080F0A1444BB051C039D1AE42CACF40C08D26176360B051C0C9E9EBF99ACF40C0CC7C073F71B051C08EB1135E82CF40C02594BE1072B051C0EC34D25279CF40C00FBA84436FB051C0EAAF575870CF40C0AD50A4FB39B051C0E77118CC5FCF40C0EA2285B2F0AF51C07573F1B73DCF40C01FBFB7E9CFAF51C047CCECF318CF40C093020B60CAAF51C065FCFB8C0BCF40C025CADE52CEAF51C0F818AC38D5CE40C077BF0AF0DDAF51C0462575029ACE40C061360186E5AF51C078D1579066CE40C0BF27D6A9F2AF51C0CC086F0F42CE40C016C0948103B051C0F20C1AFA27CE40C054FCDF1115B051C073DBBE47FDCD40C0EF1F0BD121B051C05EA10F96B1CD40C0EC866D8B32B051C070E998F38CCD40C04CE0D6DD3CB051C0535C55F65DCD40C076DEC66647B051C0198C118942CD40C0DBA337DC47B051C0037B4CA434CD40C0575A46EA3DB051C0325706D506CD40C0F0C16B9736B051C0B7B41A12F7CC40C07C65DEAAEBAF51C094F6065F98CC40C03FABCC94D6AF51C0ED9FA70183CC40C0FFCF61BEBCAF51C05C3D27BD6FCC40C0842D76FBACAF51C09278793A57CC40C043041C4295AF51C02D0B26FE28CC40C0753E3C4B90AF51C0D976DA1A11CC40C0F86D88F19AAF51C034D93F4F03CC40C0D49D279EB3AF51C092E86514CBCB40C02DEC6987BFAF51C0F8FF71C284CB40C0527E52EDD3AF51C03C17467A51CB40C055D97745F0AF51C00796236420CB40C02E1C08C902B051C019C748F608CB40C0ED6305BF0DB051C01FBFB7E9CFCA40C018B0E42A16B051C0B3CEF8BEB8CA40C0724F57772CB051C0AA656B7D91CA40C087A757CA32B051C0A16AF46A80CA40C0067FBF982DB051C0919C4CDC2ACA40C06553AEF02EB051C078EFA83121CA40C0D367075C57B051C00C23BDA8DDC940C0118AADA069B051C0944A7842AFC940C0488787307EB051C0D0F1D1E28CC940C09C3237DF88B051C0FA9B508880C940C0E884D04197B051C0DE1E84807CC940C0AAF3A8F8BFB051C091B586527BC940C030F65E7CD1B051C0DA37F7578FC940C0C576F700DDB051C09A7CB3CD8DC940C0713C9F01F5B051C08A05BEA25BC940C04A99D4D006B151C0D600A5A146C940C0271763601DB151C032CB9E0436C940C03161342BDBB051C0063065E080C840C0A7CD380D51AF51C0FA4509FA0BC540C025EA059FE6AE51C0BAF59A1E14C440C04F78094E7DAE51C022718FA50FC340C05F97E13FDDAB51C0CA703C9F01C540C0F4311F10E8AB51C0795A7EE02AC540C0AC5791D101AC51C07FDC7EF964C540C0280B5F5FEBAB51C09545611745C540C016A243E048AC51C03604C765DCC640C0D333BDC458AC51C059A5F44C2FC740C046EBA86A82AC51C0B6F468AA27C740C03C139A2496AC51C000581D39D2C740C0336C94F59BAC51C0484E266E15C840C0516B9A779CAC51C09204E10A28C840C0B8CCE9B298AC51C085EE92382BC840C0390F27309DAC51C05CE674594CC840C08BC6DADFD9AC51C027DC2BF356C940C055C1A8A44EAB51C01D75745C8DCA40C07217618A72AA51C0F56569A7E6CA40C0F5A0A014ADAA51C0BAA3FFE55ACC40C0404D2D5BEBAA51C03E096CCEC1CD40C0624CFA7B29A951C09E44847F11CE40C0A51133FB3CA951C01975ADBD4FCF40C022C2BF081AA951C0D481ACA756CF40C0C72B103D29A951C04626E0D748D040C070D05E7D3CA851C00150C58D5BD040C0D8B969334EA851C0685E0EBBEFD040C0E4874A2366A851C0C347C49448D240C0B741EDB776A851C02A1DACFF73D240C0838593347FA851C02A3A92CB7FD240C0726BD26D89A851C02D5BEB8B84D240C09143C4CDA9A851C08AC745B588D240C02E71E481C8A851C0D5B14AE999D240C048E00F3FFFA851C0ABAFAE0AD4D240C08BC22E8A1EA951C0F699B33EE5D240C0B6F7A92A34A951C0B763EAAEECD240C0BEF561BD51A951C093C7D3F203D340C04276DEC666A951C0F911BF620DD340C074D0251C7AA951C067D2A6EA1ED340C05DFC6D4F90A951C0B29FC55224D340C0D386C3D2C0A951C09088299144D340C08063CF9ECBA951C0B22AC24D46D340C08DD0CFD4EBA951C0419AB1683AD340C04792205C01AA51C08BE255D636D340C00CB1FA230CAA51C07286E28E37D340C0E3546B6116AA51C04BAC8C463ED340C0992CEE3F32AA51C0CA8CB7955ED340C0151DC9E53FAA51C0B03C484F91D340C0B5E0455F41AA51C02DE92807B3D340C0C8D0B1834AAA51C075E61E12BED340C03DB665C059AA51C061191BBAD9D340C07CF2B0506BAA51C0B058C345EED340C06BD8EF8975AA51C0E3FDB8FDF2D340C0C539EAE8B8AA51C04CA94BC631D440C0F06E6589CEAA51C0A2F0D93A38D440C0DFBF7971E2AA51C05FB69DB646D440C012312592E8AA51C010CEA78E55D440C0DE74CB0EF1AA51C0D5EC815660D440C075E5B33C0FAB51C01CD3139678D440C05473B9C150AB51C09EB7B1D991D440C085CD001764AB51C03BFC3559A3D440C0C8444AB379AB51C086C954C1A8D440C0FE0DDAAB8FAB51C0C7D5C8AEB4D440C0ECF65965A6AB51C07026A60BB1D440C095BBCFF1D1AB51C0253CA1D79FD440C059DAA9B9DCAB51C00DE02D90A0D440C0B39943520BAC51C0EE06D15AD1D440C07923F3C81FAC51C0904FC8CEDBD440C00261A75835AC51C05F97E13FDDD440C0DA0418963FAC51C0923CD7F7E1D440C0581CCEFC6AAC51C07B14AE47E1D440C0BFD4CF9B8AAC51C00A849D62D5D440C0967B8159A1AC51C028D192C7D3D440C0FB912232ACAC51C0C6F8307BD9D440C0F110C64FE3AC51C04DBD6E1118D540C04B1E4FCB0FAD51C03E5C72DC29D540C02330D63730AD51C0164ED2FC31D540C00150C58D5BAD51C0D3A57F492AD540C02B85402E71AD51C01D739EB12FD540C0AD4CF8A57EAD51C0AF264F594DD540C0C2A4F8F884AD51C0793C2D3F70D540C0D449B6BA9CAD51C0FF9254A698D540C0D5B48B69A6AD51C0B937BF61A2D540C05648F949B5AD51C0946DE00ED4D540C0E338F06AB9AD51C0778192020BD640C0B98B3045B9AD51C08141D2A755D640C095D233BDC4AD51C045F12A6B9BD640C04DBED9E6C6AD51C026FBE769C0D640C0992A1895D4AD51C02330D63730D740C07F32C687D9AD51C0DFC14F1C40D740C074232C2AE2AD51C04CA59F7076D740C0DE74CB0EF1AD51C0CD5B751DAAD740C0B79A75C6F7AD51C0437573F1B7D740C02009FB7612AE51C0FC53AA44D9D740C07EACE0B721AE51C0180B43E4F4D740C063B48EAA26AE51C0042159C004D840C0ACFF73982FAE51C03BC3D4963AD840C074D4D17135AE51C02D9622F94AD840C0D313967840AE51C06EBF7CB262D840C00403081F4AAE51C0DC627E6E68D840C02AFD84B35BAE51C09624CFF57DD840C092955F0663AE51C00C3ECDC98BD840C0847F113466AE51C00F48C2BE9DD840C0F964C57075AE51C0EF004F5AB8D840C0C87E164B91AE51C0BCE6559DD5D840C0C22FF5F3A6AE51C0E8323509DED840C0DBDFD91EBDAE51C0DC847B65DED840C007EBFF1CE6AE51C0D4997B48F8D840C061C1FD8007AF51C02313F06B24D940C0FEB7921D1BAF51C0FB5B02F04FD940C06AF6402B30AF51C026A8E15B58D940C0185B087250AF51C06B9BE27151D940C043FE99417CAF51C0E5B8533A58D940C0575C1C959BAF51C08FAB915D69D940C016BEBED6A5AF51C067D13B1570D940C057ED9A90D6AF51C048C49448A2D940C093A7ACA6EBAF51C0548F34B8ADD940C0605628D2FDAF51C02DD2C43BC0D940C0BB0F406A13B051C001A3CB9BC3D940C0C18BBE8234B051C0FA9AE5B2D1D940C092E68F696DB051C04EEE77280ADA40C0BD1B0B0A83B051C099BB96900FDA40C005508C2C99B051C07C0A80F10CDA40C09B215514AFB051C0861C5BCF10DA40C0B5A4A31CCCB051C0DE054A0A2CDA40C076887FD8D2B051C0541F48DE39DA40C0E42EC214E5B051C01DE4F56052DA40C0FDDB65BFEEB051C03108AC1C5ADA40C040BE840A0EB151C0FA7B293C68DA40C05AD6FD6321B151C0C8444AB379DA40C050E1085229B151C003603C8386DA40C05186AA984AB151C0F59F353FFEDA40C055DE8E705AB151C09B5AB6D617DB40C0C84109336DB151C0A321E3512ADB40C0F836FDD98FB151C061A6ED5F59DB40C0E02BBAF59AB151C074D0251C7ADB40C0C24CDBBFB2B151C0FA264D83A2DB40C0062FFA0AD2B151C0889CBE9EAFDB40C06D1B4641F0B151C02F8B89CDC7DB40C06326512FF8B151C004ADC090D5DB40C019AA622AFDB151C0FB3C4679E6DB40C05C1E6B4606B251C05A626534F2DB40C0C7DADFD91EB251C0EF3CF19C2DDC40C0C1C58A1A4CB251C04128EFE368DC40C01AA88C7F9FB251C01A69A9BC1DDD40C0043C69E1B2B251C0C9B08A3732DD40C0508E0244C1B251C054A703594FDD40C050FF59F3E3B251C0F3AACE6A81DD40C004013274ECB251C0E84D452A8CDD40C0DBA4A2B1F6B251C01BF33AE290DD40C0776A2E3718B351C0A06D35EB8CDD40C036CCD07822B351C0E415889E94DD40C03737A6272CB351C032384A5E9DDD40C070B6B9313DB351C0CD785BE9B5DD40C068AED3484BB351C053B29C84D2DD40C09A081B9E5EB351C07BFA08FCE1DD40C0B9FAB1497EB351C04AF1F109D9DD40C0F6B4C35F93B351C0DFBF7971E2DD40C0DBC2F352B1B351C06170CD1DFDDD40C0218FE046CAB351C02A52616C21DE40C07A17EFC7EDB351C07D5A457F68DE40C0A4E194B9F9B351C0098B8A389DDE40C0ADA580B4FFB351C01C23D923D4DE40C031EC3026FDB351C0B1DF13EB54DF40C03354C554FAB351C08A56EE0566DF40C09CA223B9FCB351C00F62670A9DDF40C07A6EA12B11B451C060B1868BDCDF40C06D58535914B451C0923F1878EEDF40C06D72F8A413B451C03BFE0B0401E040C09483D90418B451C062122EE411E040C03E25E7C41EB451C0D82B2CB81FE040C0F83768AF3EB451C00C2252D32EE040C033A48AE255B451C087FE092E56E040C084B9DDCB7DB451C07095271076E040C0C45DBD8A8CB451C0068195438BE040C0B14F00C5C8B451C0E0BE0E9C33E040C053B29C84D2B451C06EC0E78711E040C0643A747ADEB451C0C5591135D1DF40C09BE3DC26DCB451C0317903CC7CDF40C07A724D81CCB451C0CA367007EADE40C041446ADAC5B451C0EF5701BEDBDE40C02B33A5F5B7B451C08C118942CBDE40C08F6D197096B451C09AED0A7DB0DE40C0EE2422FC8BB451C0EC88433690DE40C081E9B46E83B451C05D6BEF5355DE40C05DDF878384B451C06F4BE48233DE40C0897956D28AB451C0486B0C3A21DE40C07558E1968FB451C0BBB54C86E3DD40C053EA92718CB451C0FD885FB186DD40C0E0DA899290B451C02E5393E00DDD40C042EA76F695B451C0C4793881E9DC40C0C79E3D97A9B451C06478EC67B1DC40C08CA37213B5B451C055FB743C66DC40C0A1496249B9B451C09010E50B5ADC40C0C0CDE2C5C2B451C080F0A1444BDC40C085984BAAB6B451C007EA944737DC40C0CFF753E3A5B451C0B89388F02FDC40C0008DD2A57FB451C0723271AB20DC40C0B6B9313D61B451C04DF4F92823DC40C06A16687748B451C03D2B69C537DC40C029EACC3D24B451C05F24B4E55CDC40C0EC1516DC0FB451C0C287122D79DC40C0F2B5679604B451C0B2A19BFD81DC40C04D327216F6B351C08C2FDAE385DC40C040F9BB77D4B351C05B09DD2571DC40C0A703594FADB351C0742502D53FDC40C05D33F9669BB351C06405BF0D31DC40C0124F7633A3B351C043572250FDDB40C05A492BBEA1B351C0E7012CF2EBDB40C0684293C492B351C093C5FD47A6DB40C080D250A390B351C0F697DD9387DB40C0193A765089B351C0D6743DD175DB40C095D6DF1280B351C0E20511A969DB40C06C5D6A847EB351C035ECF7C43ADB40C0F7C8E6AA79B351C0DB15FA6019DB40C0CAC342AD69B351C0967A1684F2DA40C0F6ECB94C4DB351C03CA41820D1DA40C0B9AAECBB22B351C05F984C158CDA40C0C3B645990DB351C09E7E501729DA40C0E3344415FEB251C0F5F3A62215DA40C08DB62A89ECB251C020D26F5F07DA40C00D8B51D7DAB251C0D3C08F6AD8D940C0C0ED0912DBB251C06C76A4FACED940C0289D4830D5B251C0A54DD53DB2D940C007431D56B8B251C0AE669DF17DD940C0A12C7C7DADB251C0BF4692205CD940C0F165A208A9B251C035ECF7C43AD940C033A31F0DA7B251C01D39D21918D940C070438CD7BCB251C0BD546CCCEBD840C06EA7AD11C1B251C0431A1538D9D840C040DCD5ABC8B251C0EE7BD45FAFD840C0EC33677DCAB251C087C3D2C08FD840C01FF30181CEB251C0B2A19BFD81D840C01FF30181CEB251C0A8380EBC5AD840C08066101FD8B251C04F7974232CD840C0FE261422E0B251C0A6EECA2E18D840C024D3A1D3F3B251C0C8EE022505D840C016BD5301F7B251C07F4FAC53E5D740C09964E42CECB251C037AAD381ACD740C0293FA9F6E9B251C073D6A71C93D740C0C9022670EBB251C007B29E5A7DD740C0B91CAF40F4B251C01477BCC96FD740C0EB8D5A61FAB251C06CEC12D55BD740C0DFE2E13D07B351C014CFD90242D740C0959D7E5017B351C0B3F0F5B52ED740C04012F6ED24B351C09DF6949C13D740C0FF2268CC24B351C0EFC517EDF1D640C032AEB8382AB351C0583849F3C7D640C0D00F238447B351C044C4CDA964D640C08C6A11514CB351C0965F066344D640C07AFF1F274CB351C09A7ADD2230D640C0295E656D53B351C01171732A19D640C00A3197546DB351C0618DB3E908D640C09F94490D6DB351C0656EBE11DDD540C04DBC033C69B351C0ADF71BEDB8D540C0ADDBA0F65BB351C01DACFF7398D540C0D1CB28965BB351C0812040868ED540C0A47213B534B351C01A8BA6B393D540C026E318C91EB351C0E3C4573B8AD540C0B72572C119B351C0EAAF575870D540C01D39D21918B351C0CB86359545D540C00458E4D70FB351C0444DF4F928D540C04337FB03E5B251C0336E6AA0F9D440C0C1525DC0CBB251C0FBCBEEC9C3D440C00D0055DCB8B251C0BE839F3880D440C0F81C588E90B251C0B1A888D349D440C05C5A0D897BB251C03D5FB35C36D440C0C7F0D8CF62B251C0B3D0CE6916D440C0BC5983F755B251C0603C8386FED340C043705CC64DB251C0AD6BB41CE8D340C097C79A9141B251C03CDBA337DCD340C0FC89CA8635B251C088855AD3BCD340C0FAD005F52DB251C0378DEDB5A0D340C03F8D7BF31BB251C0CEA623809BD340C0520ABABDA4B051C0AAF06778B3D440C047E867EA75B051C0AE9CBD33DAD440C09B1C3EE944B051C07A8F334DD8D440C09946938B31B051C0122EE411DCD440C0BC7A15191DB051C09C1A683EE7D440C0AAEFFCA204B051C094FB1D8A02D540C072A43330F2AF51C0594E42E90BD540C0FE8172DBBEAF51C089B5F81400D540C01366DAFE95AF51C09529E620E8D440C0B323D5777EAF51C00839EFFFE3D440C0
34	Santiago	0106000020E610000001000000010300000001000000450000009146054EB6A951C0070ABC934FB740C06BB6F292FFA851C0F299EC9FA7B740C09143C4CDA9A851C050C58D5BCCB740C0A4E2FF8EA8A851C0758E01D9EBB740C0B6300BED9CA851C0319A95ED43B840C06CE9D1544FA851C0C2DF2F664BBA40C003249A4011A851C0BDA8DDAF02BC40C017450F7C0CA851C0228B34F10EBC40C02DB1321AF9A751C05DC30C8D27BC40C055F99E9108A851C07D03931B45BC40C07C7BD7A02FA851C08200193A76BC40C00F48C2BE9DA851C0145CACA8C1BC40C050DF32A7CBA851C0CA6ABA9EE8BC40C0EE940ED6FFA851C0C217265305BD40C0527DE71725A951C0944C4EED0CBD40C032755776C1A951C0CAC16C020CBD40C08BE07F2BD9A951C0789B374E0ABD40C03F70952710AA51C02C499EEBFBBC40C01F662FDB4EAA51C06DE7FBA9F1BC40C0B58D3F51D9AA51C01E166A4DF3BC40C0AEF36F97FDAA51C0AA9ECC3FFABC40C0F6D37FD6FCAA51C0FE0E45813EBD40C031B3CF6394AB51C01C28F04E3EBD40C0AA656B7D91AB51C08A1D8D43FDBC40C0DBA337DC47AB51C02E02637D03BD40C0A452EC681CAB51C07FA31D37FCBC40C0C956975302AB51C07E3B8908FFBC40C0F31DFCC401AB51C083BEF4F6E7BC40C06BB933130CAB51C0A1BAB9F8DBBC40C0102043C70EAB51C0DC679599D2BC40C0FD4CBD6E11AB51C05D3123BC3DBC40C00937195586AB51C04A5E9D6340BC40C095D6DF1280AB51C049BC3C9D2BBC40C0821ABE8575AB51C02444F98216BC40C0C24D469561AB51C0E9297288B8B940C044F8174163AB51C0088ECBB8A9B940C07D5D86FF74AB51C0BDA94885B1B940C0B284B53176AB51C05649641F64B940C0BB48A12C7CAB51C0E23AC61517B940C09624CFF57DAB51C08ECA4DD4D2B840C06473D53C47AC51C014B35E0CE5B840C00821205F42AC51C038BF61A241B840C021E527D53EAC51C0F1129CFA40B840C08F37F92D3AAC51C067F2CD3637B840C00B09185DDEAB51C0AFB5F7A92AB840C0DB6AD619DFAB51C05664744012B840C0E69315C3D5AB51C0352A70B20DB840C0459C4EB2D5AB51C0382EE3A606B840C05B087250C2AB51C03F1F65C405B840C08A58C4B0C3AB51C00EDC813AE5B740C03A5D16139BAB51C022FAB5F5D3B740C066DAFE9595AB51C090C01F7EFEB740C06B80D250A3AB51C095490D6D00B840C04D81CCCEA2AB51C0E82E89B322B840C050FD834886AB51C002F390291FB840C0C30FCEA78EAB51C09DF529C764B740C01BF33AE290AB51C0E621533E04B740C0A5F622DA8EAB51C03BAA9A20EAB640C07555A01683AB51C0A14CA3C9C5B640C03FA9F6E978AB51C0B66AD784B4B640C096D05D1267AB51C0FA0CA837A3B640C0026729594EAB51C03082C64CA2B640C02F36AD1402AB51C01E8B6D52D1B640C0649126DE01AB51C0C6DB4AAFCDB640C08FA67A32FFAA51C08ECA4DD4D2B640C069FD2D01F8AA51C07120240B98B640C0C7F2AE7AC0AA51C08BC058DFC0B640C03526C45C52AA51C0912BF52C08B740C09146054EB6A951C0070ABC934FB740C0
35	Vitacura	0106000020E610000001000000010300000001000000680000002B357BA015A551C0B7EEE6A90EAD40C06D1B4641F0A451C043AB933314AD40C046072461DFA451C00C1F115322AD40C00BD28C45D3A451C010919A7631AD40C03997E2AAB2A451C0D0D4EB1681AD40C002B7EEE6A9A451C0C5ABAC6D8AAD40C03ECC5EB69DA451C086A92D7590AD40C04FCC7A3194A451C0390CE6AF90AD40C0895C70067FA451C0FC54151A88AD40C0295E656D53A451C095D6DF1280AD40C07104A9143BA451C0699082A790AD40C0E1EF17B325A451C0DC476E4DBAAD40C01CD13DEB1AA451C09B75C6F7C5AD40C0B9162D40DBA351C0626A4B1DE4AD40C0A24621C9ACA351C0C18F6AD8EFAD40C0B75ED38382A351C0CD3D247CEFAD40C04089CF9D60A351C062D8614CFAAD40C007B64AB038A351C09CA223B9FCAD40C030293E3E21A351C0651C23D923AE40C0569BFF571DA351C027A5A0DB4BAE40C07619FED30DA351C0C0594A9693AE40C03541D47D00A351C0C93D5DDDB1AE40C0D0D6C1C1DEA251C00C3D62F4DCAE40C0954737C2A2A251C0B821C66B5EAF40C040683D7C99A251C0DEE4B7E864AF40C0795C548B88A251C00A3197546DAF40C0F96871C630A251C0A0E238F06AAF40C0FC8D76DCF0A151C056664AEB6FAF40C06D59BE2EC3A151C0C233A14962AF40C041B62C5F97A151C05C001AA54BAF40C0EC8502B683A151C0ECC039234AAF40C074999A046FA151C0AF43352559AF40C01B0E4B033FA151C0A14ACD1E68AF40C0D6C6D8092FA151C0193A765089AF40C0BA1281EA1FA151C0259012BBB6AF40C086048C2E6FA151C04223D8B8FEAF40C0D00EB8AE98A151C057B5A4A31CB040C05BB1BFEC9EA151C08D47A98427B040C0D53C47E4BBA151C06B64575A46B040C0BCB20B06D7A151C0E1D4079277B040C0B74604E3E0A151C055A3570394B040C0747D1F0E12A251C0F3C98AE1EAB040C0CCB4FD2B2BA251C03DD7F7E120B140C0588E90813CA251C09082A7902BB140C04AB54FC763A251C02387889B53B140C0ACAC6D8AC7A251C0EE9579ABAEB140C0800EF3E505A351C0E3C3EC65DBB140C071C79BFC16A351C0FDF50A0BEEB140C01E3526C45CA351C0583A1F9E25B240C0BA84436FF1A351C0F3AD0FEB8DB240C02EC901BB9AA451C0A08CF161F6B240C02A5778978BA551C04D874ECFBBB340C0C7BAB88D06A651C0700B96EA02B440C04A7EC4AF58A651C056D80C7041B440C0D0251C7A8BA651C01DC70F9546B440C026FBE769C0A651C086E7A56263B440C02E01F8A754A751C04C512E8D5FB440C050FEEE1D35A751C0B344679945B440C04E5FCFD72CA751C0DDEEE53E39B440C052465C001AA751C061C1FD8007B440C0A3CD716E13A751C0BB9866BAD7B340C09D2ADF3312A751C0C8B5A1629CB340C03C4F3C670BA751C0B2135E8253B340C0D1AFAD9FFEA651C0118B187618B340C0840F255AF2A651C0978BF84ECCB240C0FE261422E0A651C0AEBA0ED594B240C05F43705CC6A651C017F3734353B240C0A1A17F828BA651C067F3380CE6B140C0FF243E7782A651C0A2B77878CFB140C060C9552C7EA651C048FE60E0B9B140C0DDB6EF517FA651C083F6EAE3A1B140C032CA332F87A651C0CA17B49080B140C02BDCF29194A651C0E2395B4068B140C0DA3A38D89BA651C03526C45C52B140C000FE2955A2A651C0A051BAF42FB140C010E7E104A6A651C099840B7904B140C0A10F96B1A1A651C0A1A3552DE9B040C0E9B81AD995A651C0E65C8AABCAB040C028B517D176A651C0AF3F89CF9DB040C0E21FB6F468A651C06AC18BBE82B040C08A3C49BA66A651C0BC79AA436EB040C01E6CB1DB67A651C0060E68E90AB040C0F75AD07B63A651C0710514EAE9AF40C044DB317557A651C0E36C3A02B8AF40C02C11A8FE41A651C04BAB21718FAF40C045BB0A293FA651C0B153AC1A84AF40C0EE258DD13AA651C0A626C11BD2AE40C02654707841A651C067B62BF4C1AE40C09337C0CC77A651C0B0FF3A376DAE40C06B2DCC423BA651C0D0D2156C23AE40C0FC389A232BA651C0BBD23252EFAD40C02578431A15A651C000581D39D2AD40C069ACFD9DEDA551C0ACCABE2B82AD40C00839EFFFE3A551C09FCBD42478AD40C0B0E42A16BFA551C0EA92718C64AD40C0AEA0698995A551C0DBF7A8BF5EAD40C0ABCDFFAB8EA551C0A3C9C51858AD40C0C153C8957AA551C03B8C497F2FAD40C0E202D0285DA551C0A46C91B41BAD40C03EE76ED74BA551C0B64C86E3F9AC40C07C9BFEEC47A551C004013274ECAC40C08C3045B934A551C0E013EB54F9AC40C09031772D21A551C0B82231410DAD40C02B357BA015A551C0B7EEE6A90EAD40C0
\.


--
-- Data for Name: evento_seguimiento; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.evento_seguimiento (id, paquete_id, estado, descripcion, fecha) FROM stdin;
1	1	Registrado	Alta de demostración	2026-12-29 22:11:50.093494
2	1	En reparto	Asignado a la ruta 1	2026-12-29 22:11:51.211427
3	1	Entregado	Entregado al destinatario	2026-12-29 22:11:51.211818
4	2	Registrado	Alta de demostración	2026-12-29 22:11:50.093494
5	2	En reparto	Asignado a la ruta 2	2026-12-29 22:11:51.214007
6	2	Entregado	Entregado al destinatario	2026-12-29 22:11:51.214215
7	3	Registrado	Alta de demostración	2026-12-29 22:11:50.093494
8	3	En reparto	Asignado a la ruta 3	2026-12-29 22:11:51.215366
9	3	Entregado	Entregado al destinatario	2026-12-29 22:11:51.215578
10	4	Registrado	Alta de demostración	2026-12-29 22:11:50.093494
11	4	En reparto	Asignado a la ruta 4	2026-12-29 22:11:51.216848
12	4	Entregado	Entregado al destinatario	2026-12-29 22:11:51.217003
13	5	Registrado	Alta de demostración	2026-12-29 22:11:50.093494
14	5	En reparto	Asignado a la ruta 5	2026-12-29 22:11:51.217684
15	6	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
16	7	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
17	8	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
18	9	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
19	9	En centro	Recibido en el centro	2026-12-29 22:11:50.093494
20	10	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
21	11	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
22	11	En centro	Recibido en el centro	2026-12-29 22:11:50.093494
23	12	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
24	13	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
25	13	En reparto	Asignado a la ruta 6	2026-12-29 22:11:51.223275
26	14	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
27	14	En reparto	Asignado a la ruta 7	2026-12-29 22:11:51.223752
28	14	Entregado	Entregado al destinatario	2026-12-29 22:11:51.224161
29	15	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
30	15	En reparto	Asignado a la ruta 8	2026-12-29 22:11:51.224571
31	15	Reprogramado	Intento fallido 1 (Cliente ausente); reprogramado	2026-12-29 22:11:51.225017
32	16	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
33	16	En reparto	Asignado a la ruta 9	2026-12-29 22:11:51.225298
34	16	Reprogramado	Intento fallido 1 (Cliente ausente); reprogramado	2026-12-29 22:11:51.225524
35	16	En reparto	Asignado a la ruta 10	2026-12-29 22:11:51.225788
36	16	Reprogramado	Intento fallido 2 (Dirección sin acceso); reprogramado	2026-12-29 22:11:51.225984
37	17	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
38	17	En reparto	Asignado a la ruta 11	2026-12-29 22:11:51.22623
39	17	Reprogramado	Intento fallido 1 (Cliente ausente); reprogramado	2026-12-29 22:11:51.226573
40	17	En reparto	Asignado a la ruta 12	2026-12-29 22:11:51.226915
41	18	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
42	19	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
43	20	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
44	20	En centro	Recibido en el centro	2026-12-29 22:11:50.093494
45	21	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
46	22	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
47	22	En centro	Recibido en el centro	2026-12-29 22:11:50.093494
48	23	Registrado	Alta de demostración geoespacial	2026-12-29 22:11:50.093494
\.


--
-- Data for Name: paquete; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.paquete (id, codigo, estado, peso, volumen, direccion_destino, intentos, fecha_compromiso, fecha_reprogramada, despachado_at, entregado_at, cliente_id, centro_id, ubicacion_destino, ubicacion_entrega, paquete_origen_id) FROM stdin;
1	G5-DEMO-1	Entregado	2.00	0.50	Av. Providencia 1234, Providencia	0	2026-12-30 22:11:50.093494	\N	2026-12-29 22:11:50.093494	2026-12-29 22:11:50.093494	4	1	0101000020E6100000BA490C022BA751C06666666666B640C0	0101000020E6100000A5BDC11726A751C02D211FF46CB640C0	\N
2	G5-DEMO-2	Entregado	2.00	0.50	Av. Irarrazaval 2500, Nunoa	0	2026-12-28 22:11:50.093494	\N	2026-12-29 22:11:50.093494	2026-12-29 22:11:50.093494	4	1	0101000020E61000006666666666A651C0273108AC1CBA40C0	0101000020E610000051DA1B7C61A651C0EEEBC03923BA40C0	\N
3	G5-DEMO-3	Entregado	2.00	0.50	Huerfanos 1117, Santiago	0	2026-12-30 22:11:50.093494	\N	2026-12-29 22:11:50.093494	2026-12-29 22:11:50.093494	4	1	0101000020E6100000448B6CE7FBA951C0B81E85EB51B840C0	0101000020E61000002EFF21FDF6A951C07FD93D7958B840C0	\N
4	G5-DEMO-4	Entregado	2.00	0.50	Av. Libertador Bernardo O'Higgins 3470, Estacion Central	0	2026-12-28 22:11:50.093494	\N	2026-12-29 22:11:50.093494	2026-12-29 22:11:50.093494	4	1	0101000020E6100000C1CAA145B6AB51C060E5D022DBB940C0	0101000020E6100000AB3E575BB1AB51C027A089B0E1B940C0	\N
5	G5-DEMO-5	En reparto	2.00	0.50	Av. Departamental 1500, Macul	0	2026-12-30 22:11:50.093494	\N	2026-12-29 22:11:50.093494	\N	4	1	0101000020E61000001F85EB51B8A651C0AE47E17A14BE40C0	\N	\N
6	G5-GEO-01	Registrado	3.50	0.60	Av. Providencia 2124, Providencia	0	2026-12-31 22:11:50.093494	\N	\N	\N	4	1	0101000020E61000007B14AE47E1A651C0AE47E17A14B640C0	\N	\N
7	G5-GEO-02	Registrado	1.20	0.20	Av. Pedro de Valdivia 1215, Providencia	0	2026-12-30 22:11:50.093494	\N	\N	\N	4	1	0101000020E6100000D7A3703D0AA751C0F4FDD478E9B640C0	\N	\N
8	G5-GEO-03	Registrado	6.00	1.10	Av. Grecia 840, Nunoa	0	2027-01-01 22:11:50.093494	\N	\N	\N	4	1	0101000020E61000007593180456A651C0EE7C3F355EBA40C0	\N	\N
9	G5-GEO-04	En centro	2.40	0.40	Av. Irarrazaval 3100, Nunoa	0	2026-12-30 22:11:50.093494	\N	\N	\N	4	1	0101000020E61000003BDF4F8D97A651C0273108AC1CBA40C0	\N	\N
10	G5-GEO-05	Registrado	0.80	0.10	Bandera 341, Santiago	0	2026-12-31 22:11:50.093494	\N	\N	\N	4	1	0101000020E6100000F6285C8FC2A951C0E3A59BC420B840C0	\N	\N
11	G5-GEO-06	En centro	4.00	0.70	Av. Portugal 120, Santiago	0	2026-12-30 22:11:50.093494	\N	\N	\N	4	1	0101000020E6100000713D0AD7A3A851C00C022B8716B940C0	\N	\N
12	G5-GEO-07	Registrado	2.20	0.30	San Diego 540, Santiago	0	2027-01-02 22:11:50.093494	\N	\N	\N	4	1	0101000020E6100000A8C64B3789A951C0EE7C3F355EBA40C0	\N	\N
13	G5-GEO-08	En reparto	5.50	0.90	Alameda 3100, Estacion Central	0	2026-12-30 22:11:50.093494	\N	2026-12-29 22:11:50.093494	\N	4	1	0101000020E610000008AC1C5A64AB51C07D3F355EBAB940C0	\N	\N
14	G5-GEO-09	Entregado	1.50	0.30	Exposicion 270, Estacion Central	0	2026-12-28 22:11:50.093494	\N	2026-12-29 22:11:50.093494	2026-12-29 22:11:50.093494	4	1	0101000020E61000002506819543AB51C0EE7C3F355EBA40C0	0101000020E6100000C1A8A44E40AB51C08A1F63EE5ABA40C0	\N
15	G5-GEO-10	Reprogramado	3.00	0.50	Av. Carrascal 4500, Quinta Normal	1	2026-12-28 22:11:50.093494	2026-12-30 22:11:50.093494	2026-12-29 22:11:50.093494	\N	4	1	0101000020E6100000C1CAA145B6AB51C09EEFA7C64BB740C0	\N	\N
16	G5-GEO-11	Reprogramado	2.80	0.50	Gran Avenida 3500, San Miguel	2	2026-12-27 22:11:50.093494	2026-12-30 22:11:50.093494	2026-12-29 22:11:50.093494	\N	4	1	0101000020E61000009A99999999A951C01F85EB51B8BE40C0	\N	\N
17	G5-GEO-12	En reparto	4.50	0.80	Av. Vicuna Mackenna 6500, San Joaquin	1	2026-12-30 22:11:50.093494	\N	2026-12-29 22:11:50.093494	\N	4	1	0101000020E6100000BA490C022BA751C01F85EB51B8BE40C0	\N	\N
18	G5-GEO-13	Registrado	2.00	0.40	Av. Pajaritos 3000, Maipu	0	2026-12-31 22:11:50.093494	\N	\N	\N	4	3	0101000020E61000008D976E1283B051C0E3A59BC420C040C0	\N	\N
19	G5-GEO-14	Registrado	3.20	0.60	Av. Los Pajaritos 1500, Maipu	0	2026-12-30 22:11:50.093494	\N	\N	\N	4	3	0101000020E61000000000000000B051C052B81E85EBC140C0	\N	\N
20	G5-GEO-15	En centro	1.00	0.20	Av. Pedro Aguirre Cerda 6500, Cerrillos	0	2027-01-01 22:11:50.093494	\N	\N	\N	4	3	0101000020E61000003BDF4F8D97AE51C0736891ED7CBF40C0	\N	\N
21	G5-GEO-16	Registrado	7.50	1.40	Camino a Rinconada 1100, Maipu	0	2026-12-31 22:11:50.093494	\N	\N	\N	4	3	0101000020E6100000C3F5285C8FB251C0E17A14AE47C140C0	\N	\N
22	G5-GEO-17	En centro	2.60	0.50	Av. 5 de Abril 400, Maipu	0	2026-12-30 22:11:50.093494	\N	\N	\N	4	3	0101000020E6100000FED478E926B151C0AE47E17A14BE40C0	\N	\N
23	G5-GEO-18	Registrado	0.90	0.20	Av. Americo Vespucio 1900, Maipu	0	2026-12-31 22:11:50.093494	\N	\N	\N	4	3	0101000020E610000052B81E85EBB151C014AE47E17AC440C0	\N	\N
\.


--
-- Data for Name: posicion_vehiculo; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.posicion_vehiculo (id, vehiculo_id, ubicacion, registrada_at) FROM stdin;
\.


--
-- Data for Name: repartidor; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.repartidor (id, usuario_id, centro_id) FROM stdin;
1	2	1
2	3	1
3	6	1
4	7	1
\.


--
-- Data for Name: ruta; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.ruta (id, centro_id, repartidor_id, vehiculo_id, fecha, trazado) FROM stdin;
1	1	1	1	2026-12-29 22:11:50.093494	\N
2	1	1	1	2026-12-29 22:11:50.093494	\N
3	1	2	1	2026-12-29 22:11:50.093494	\N
4	1	2	1	2026-12-29 22:11:50.093494	\N
5	1	2	1	2026-12-29 22:11:50.093494	\N
6	1	1	1	2026-12-29 22:11:50.093494	\N
7	1	1	1	2026-12-29 22:11:50.093494	\N
8	1	1	1	2026-12-29 22:11:50.093494	\N
9	1	1	1	2026-12-29 22:11:50.093494	\N
10	1	1	1	2026-12-29 22:11:50.093494	\N
11	1	1	1	2026-12-29 22:11:50.093494	\N
12	1	1	1	2026-12-29 22:11:50.093494	\N
\.


--
-- Data for Name: ruta_paquete; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.ruta_paquete (ruta_id, paquete_id, resultado, fecha_resultado, orden) FROM stdin;
1	1	Entregado	2026-12-29 22:11:50.093494	\N
2	2	Entregado	2026-12-29 22:11:50.093494	\N
3	3	Entregado	2026-12-29 22:11:50.093494	\N
4	4	Entregado	2026-12-29 22:11:50.093494	\N
5	5	Pendiente	\N	\N
6	13	Pendiente	\N	\N
7	14	Entregado	2026-12-29 22:11:50.093494	\N
8	15	Fallido	2026-12-29 22:11:50.093494	\N
9	16	Fallido	2026-12-29 22:11:50.093494	\N
10	16	Fallido	2026-12-29 22:11:50.093494	\N
11	17	Fallido	2026-12-29 22:11:50.093494	\N
12	17	Pendiente	\N	\N
\.


--
-- Data for Name: spatial_ref_sys; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.spatial_ref_sys (srid, auth_name, auth_srid, srtext, proj4text) FROM stdin;
\.


--
-- Data for Name: usuario; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.usuario (id, nombre, email, rol, keycloak_id) FROM stdin;
1	despachador	despachador@grupo5.cl	despachador	50000000-0000-4000-8000-000000000001
2	repartidor1	repartidor1@grupo5.cl	repartidor	50000000-0000-4000-8000-000000000002
3	repartidor2	repartidor2@grupo5.cl	repartidor	50000000-0000-4000-8000-000000000003
4	cliente1	cliente1@grupo5.cl	cliente	50000000-0000-4000-8000-000000000004
5	cliente2	cliente2@grupo5.cl	cliente	50000000-0000-4000-8000-000000000005
6	repartidor3	repartidor3@grupo5.cl	repartidor	50000000-0000-4000-8000-000000000006
7	repartidor4	repartidor4@grupo5.cl	repartidor	50000000-0000-4000-8000-000000000007
\.


--
-- Data for Name: vehiculo; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.vehiculo (id, patente, capacidad_peso, capacidad_volumen, centro_id) FROM stdin;
1	G5-TEST	100.00	10.00	1
2	G5-RUTA-2	100.00	10.00	1
3	G5-RUTA-3	100.00	10.00	1
\.


--
-- Data for Name: geocode_settings; Type: TABLE DATA; Schema: tiger; Owner: -
--

COPY tiger.geocode_settings (name, setting, unit, category, short_desc) FROM stdin;
\.


--
-- Data for Name: pagc_gaz; Type: TABLE DATA; Schema: tiger; Owner: -
--

COPY tiger.pagc_gaz (id, seq, word, stdword, token, is_custom) FROM stdin;
\.


--
-- Data for Name: pagc_lex; Type: TABLE DATA; Schema: tiger; Owner: -
--

COPY tiger.pagc_lex (id, seq, word, stdword, token, is_custom) FROM stdin;
\.


--
-- Data for Name: pagc_rules; Type: TABLE DATA; Schema: tiger; Owner: -
--

COPY tiger.pagc_rules (id, rule, is_custom) FROM stdin;
\.


--
-- Data for Name: topology; Type: TABLE DATA; Schema: topology; Owner: -
--

COPY topology.topology (id, name, srid, "precision", hasz) FROM stdin;
\.


--
-- Data for Name: layer; Type: TABLE DATA; Schema: topology; Owner: -
--

COPY topology.layer (topology_id, layer_id, schema_name, table_name, feature_column, feature_type, level, child_id) FROM stdin;
\.


--
-- Name: auditoria_direccion_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.auditoria_direccion_id_seq', 1, false);


--
-- Name: centro_distribucion_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.centro_distribucion_id_seq', 3, true);


--
-- Name: comuna_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.comuna_id_seq', 35, true);


--
-- Name: evento_seguimiento_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.evento_seguimiento_id_seq', 48, true);


--
-- Name: paquete_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.paquete_id_seq', 23, true);


--
-- Name: posicion_vehiculo_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.posicion_vehiculo_id_seq', 1, false);


--
-- Name: repartidor_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.repartidor_id_seq', 4, true);


--
-- Name: ruta_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.ruta_id_seq', 12, true);


--
-- Name: usuario_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.usuario_id_seq', 7, true);


--
-- Name: vehiculo_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.vehiculo_id_seq', 3, true);


--
-- Name: topology_id_seq; Type: SEQUENCE SET; Schema: topology; Owner: -
--

SELECT pg_catalog.setval('topology.topology_id_seq', 1, false);


--
-- Name: auditoria_direccion auditoria_direccion_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auditoria_direccion
    ADD CONSTRAINT auditoria_direccion_pkey PRIMARY KEY (id);


--
-- Name: centro_distribucion centro_distribucion_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.centro_distribucion
    ADD CONSTRAINT centro_distribucion_pkey PRIMARY KEY (id);


--
-- Name: comuna comuna_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comuna
    ADD CONSTRAINT comuna_nombre_key UNIQUE (nombre);


--
-- Name: comuna comuna_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comuna
    ADD CONSTRAINT comuna_pkey PRIMARY KEY (id);


--
-- Name: evento_seguimiento evento_seguimiento_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.evento_seguimiento
    ADD CONSTRAINT evento_seguimiento_pkey PRIMARY KEY (id);


--
-- Name: paquete paquete_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paquete
    ADD CONSTRAINT paquete_codigo_key UNIQUE (codigo);


--
-- Name: paquete paquete_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paquete
    ADD CONSTRAINT paquete_pkey PRIMARY KEY (id);


--
-- Name: ruta_paquete pk_ruta_paquete; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ruta_paquete
    ADD CONSTRAINT pk_ruta_paquete PRIMARY KEY (ruta_id, paquete_id);


--
-- Name: posicion_vehiculo posicion_vehiculo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.posicion_vehiculo
    ADD CONSTRAINT posicion_vehiculo_pkey PRIMARY KEY (id);


--
-- Name: repartidor repartidor_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.repartidor
    ADD CONSTRAINT repartidor_pkey PRIMARY KEY (id);


--
-- Name: repartidor repartidor_usuario_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.repartidor
    ADD CONSTRAINT repartidor_usuario_id_key UNIQUE (usuario_id);


--
-- Name: ruta ruta_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ruta
    ADD CONSTRAINT ruta_pkey PRIMARY KEY (id);


--
-- Name: usuario usuario_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario
    ADD CONSTRAINT usuario_email_key UNIQUE (email);


--
-- Name: usuario usuario_keycloak_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario
    ADD CONSTRAINT usuario_keycloak_id_key UNIQUE (keycloak_id);


--
-- Name: usuario usuario_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario
    ADD CONSTRAINT usuario_pkey PRIMARY KEY (id);


--
-- Name: vehiculo vehiculo_patente_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.vehiculo
    ADD CONSTRAINT vehiculo_patente_key UNIQUE (patente);


--
-- Name: vehiculo vehiculo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.vehiculo
    ADD CONSTRAINT vehiculo_pkey PRIMARY KEY (id);


--
-- Name: idx_centro_distribucion_cobertura_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_centro_distribucion_cobertura_gist ON public.centro_distribucion USING gist (cobertura);


--
-- Name: idx_centro_distribucion_ubicacion_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_centro_distribucion_ubicacion_gist ON public.centro_distribucion USING gist (ubicacion);


--
-- Name: idx_comuna_geom_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_comuna_geom_gist ON public.comuna USING gist (geom);


--
-- Name: idx_evento_seguimiento_paquete_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_evento_seguimiento_paquete_fecha ON public.evento_seguimiento USING btree (paquete_id, fecha, id);


--
-- Name: idx_mv_fallidas_comuna; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_mv_fallidas_comuna ON public.mv_entregas_fallidas_comuna USING btree (comuna_id);


--
-- Name: idx_mv_fallidas_geom_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_mv_fallidas_geom_gist ON public.mv_entregas_fallidas_comuna USING gist (geom);


--
-- Name: idx_mv_rendimiento_centro_repartidor; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_mv_rendimiento_centro_repartidor ON public.mv_rendimiento_entregas USING btree (centro_id, repartidor_id);


--
-- Name: idx_paquete_codigo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_paquete_codigo ON public.paquete USING hash (codigo);


--
-- Name: idx_paquete_estado; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_paquete_estado ON public.paquete USING btree (estado);


--
-- Name: idx_paquete_ubicacion_destino_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_paquete_ubicacion_destino_gist ON public.paquete USING gist (ubicacion_destino);


--
-- Name: idx_paquete_ubicacion_entrega_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_paquete_ubicacion_entrega_gist ON public.paquete USING gist (ubicacion_entrega);


--
-- Name: idx_posicion_vehiculo_reciente; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_posicion_vehiculo_reciente ON public.posicion_vehiculo USING btree (vehiculo_id, registrada_at DESC);


--
-- Name: idx_posicion_vehiculo_ubicacion_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_posicion_vehiculo_ubicacion_gist ON public.posicion_vehiculo USING gist (ubicacion);


--
-- Name: idx_ruta_trazado_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ruta_trazado_gist ON public.ruta USING gist (trazado);


--
-- Name: uq_ruta_paquete_pendiente; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_ruta_paquete_pendiente ON public.ruta_paquete USING btree (paquete_id) WHERE ((resultado)::text = 'Pendiente'::text);


--
-- Name: auditoria_direccion auditoria_inmutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER auditoria_inmutable BEFORE DELETE OR UPDATE ON public.auditoria_direccion FOR EACH ROW EXECUTE FUNCTION public.proteger_auditoria();


--
-- Name: vehiculo capacidad_modificada; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER capacidad_modificada BEFORE UPDATE ON public.vehiculo FOR EACH ROW EXECUTE FUNCTION public.proteger_vehiculo();


--
-- Name: ruta_paquete coherencia_asignacion; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER coherencia_asignacion BEFORE INSERT OR DELETE ON public.ruta_paquete FOR EACH ROW EXECUTE FUNCTION public.proteger_asignacion();


--
-- Name: ruta_paquete coherencia_asignacion_cambio; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER coherencia_asignacion_cambio BEFORE UPDATE OF ruta_id, paquete_id, resultado, fecha_resultado ON public.ruta_paquete FOR EACH ROW EXECUTE FUNCTION public.proteger_asignacion();


--
-- Name: ruta coherencia_ruta; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER coherencia_ruta BEFORE INSERT OR UPDATE ON public.ruta FOR EACH ROW EXECUTE FUNCTION public.proteger_ruta();


--
-- Name: paquete destination_audit_before_update; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER destination_audit_before_update BEFORE UPDATE OF direccion_destino ON public.paquete FOR EACH ROW EXECUTE FUNCTION public.audit_destination_change();


--
-- Name: paquete destino_devolucion; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER destino_devolucion BEFORE INSERT ON public.paquete FOR EACH ROW EXECUTE FUNCTION public.completar_destino_devolucion();


--
-- Name: paquete destino_final; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER destino_final BEFORE UPDATE OF ubicacion_destino ON public.paquete FOR EACH ROW EXECUTE FUNCTION public.proteger_destino_final();


--
-- Name: paquete entrega_gps; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER entrega_gps BEFORE UPDATE OF estado ON public.paquete FOR EACH ROW WHEN ((((new.estado)::text = 'Entregado'::text) AND ((old.estado)::text IS DISTINCT FROM 'Entregado'::text))) EXECUTE FUNCTION public.validar_entrega_gps();


--
-- Name: repartidor perfil_repartidor; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER perfil_repartidor BEFORE INSERT OR UPDATE ON public.repartidor FOR EACH ROW EXECUTE FUNCTION public.validar_perfiles();


--
-- Name: usuario perfil_usuario; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER perfil_usuario BEFORE UPDATE ON public.usuario FOR EACH ROW EXECUTE FUNCTION public.validar_perfiles();


--
-- Name: paquete proteger_ciclo; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER proteger_ciclo BEFORE INSERT OR UPDATE ON public.paquete FOR EACH ROW EXECUTE FUNCTION public.proteger_paquete();


--
-- Name: ruta_paquete route_capacity_before_insert; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER route_capacity_before_insert BEFORE INSERT ON public.ruta_paquete FOR EACH ROW EXECUTE FUNCTION public.check_route_capacity();


--
-- Name: auditoria_direccion fk_auditoria_paquete; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auditoria_direccion
    ADD CONSTRAINT fk_auditoria_paquete FOREIGN KEY (paquete_id) REFERENCES public.paquete(id);


--
-- Name: auditoria_direccion fk_auditoria_usuario; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auditoria_direccion
    ADD CONSTRAINT fk_auditoria_usuario FOREIGN KEY (usuario_id) REFERENCES public.usuario(id);


--
-- Name: evento_seguimiento fk_evento_paquete; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.evento_seguimiento
    ADD CONSTRAINT fk_evento_paquete FOREIGN KEY (paquete_id) REFERENCES public.paquete(id);


--
-- Name: paquete fk_paquete_centro; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paquete
    ADD CONSTRAINT fk_paquete_centro FOREIGN KEY (centro_id) REFERENCES public.centro_distribucion(id);


--
-- Name: paquete fk_paquete_cliente; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paquete
    ADD CONSTRAINT fk_paquete_cliente FOREIGN KEY (cliente_id) REFERENCES public.usuario(id);


--
-- Name: paquete fk_paquete_origen; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paquete
    ADD CONSTRAINT fk_paquete_origen FOREIGN KEY (paquete_origen_id) REFERENCES public.paquete(id) ON DELETE RESTRICT;


--
-- Name: posicion_vehiculo fk_posicion_vehiculo; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.posicion_vehiculo
    ADD CONSTRAINT fk_posicion_vehiculo FOREIGN KEY (vehiculo_id) REFERENCES public.vehiculo(id);


--
-- Name: repartidor fk_repartidor_centro; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.repartidor
    ADD CONSTRAINT fk_repartidor_centro FOREIGN KEY (centro_id) REFERENCES public.centro_distribucion(id);


--
-- Name: repartidor fk_repartidor_usuario; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.repartidor
    ADD CONSTRAINT fk_repartidor_usuario FOREIGN KEY (usuario_id) REFERENCES public.usuario(id);


--
-- Name: ruta fk_ruta_centro; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ruta
    ADD CONSTRAINT fk_ruta_centro FOREIGN KEY (centro_id) REFERENCES public.centro_distribucion(id);


--
-- Name: ruta_paquete fk_ruta_paquete_paquete; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ruta_paquete
    ADD CONSTRAINT fk_ruta_paquete_paquete FOREIGN KEY (paquete_id) REFERENCES public.paquete(id) ON DELETE RESTRICT;


--
-- Name: ruta_paquete fk_ruta_paquete_ruta; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ruta_paquete
    ADD CONSTRAINT fk_ruta_paquete_ruta FOREIGN KEY (ruta_id) REFERENCES public.ruta(id) ON DELETE RESTRICT;


--
-- Name: ruta fk_ruta_repartidor; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ruta
    ADD CONSTRAINT fk_ruta_repartidor FOREIGN KEY (repartidor_id) REFERENCES public.repartidor(id);


--
-- Name: ruta fk_ruta_vehiculo; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ruta
    ADD CONSTRAINT fk_ruta_vehiculo FOREIGN KEY (vehiculo_id) REFERENCES public.vehiculo(id);


--
-- Name: vehiculo fk_vehiculo_centro; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.vehiculo
    ADD CONSTRAINT fk_vehiculo_centro FOREIGN KEY (centro_id) REFERENCES public.centro_distribucion(id);


--
-- Name: mv_entregas_fallidas_comuna; Type: MATERIALIZED VIEW DATA; Schema: public; Owner: -
--

REFRESH MATERIALIZED VIEW public.mv_entregas_fallidas_comuna;


--
-- Name: mv_rendimiento_entregas; Type: MATERIALIZED VIEW DATA; Schema: public; Owner: -
--

REFRESH MATERIALIZED VIEW public.mv_rendimiento_entregas;


--
-- PostgreSQL database dump complete
--

