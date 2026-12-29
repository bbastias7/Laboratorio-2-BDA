\set ON_ERROR_STOP on
-- Aserciones espaciales de Lab 2 (solo lectura). Ejecutar sobre una base recién instalada:
--   psql -U logistica -d logistica_g5 -v ON_ERROR_STOP=1 -f backend/tests/espacial.sql
DO $$ DECLARE faltan text; n integer;
BEGIN
 -- 1. PostGIS instalado.
 IF NOT EXISTS(SELECT 1 FROM pg_extension WHERE extname='postgis') THEN
  RAISE EXCEPTION 'La extensión postgis no está instalada';
 END IF;

 -- 2. Todas las columnas geométricas del esquema public tienen un índice GIST.
 SELECT string_agg(g.f_table_name||'.'||g.f_geometry_column, ', ') INTO faltan
   FROM geometry_columns g
  WHERE g.f_table_schema='public' AND NOT EXISTS(
   SELECT 1 FROM pg_index i
     JOIN pg_class t ON t.oid=i.indrelid JOIN pg_namespace ns ON ns.oid=t.relnamespace
     JOIN pg_class ix ON ix.oid=i.indexrelid JOIN pg_am am ON am.oid=ix.relam
     JOIN pg_attribute a ON a.attrelid=t.oid AND a.attnum=i.indkey[0]
    WHERE ns.nspname='public' AND t.relname=g.f_table_name AND a.attname=g.f_geometry_column
      AND am.amname='gist');
 IF faltan IS NOT NULL THEN RAISE EXCEPTION 'Columnas geométricas sin índice GIST: %', faltan; END IF;
 SELECT count(*) INTO n FROM geometry_columns WHERE f_table_schema='public';
 IF n < 7 THEN RAISE EXCEPTION 'Se esperaban al menos 7 columnas geométricas, hay %', n; END IF;

 -- 3. Cada centro tiene ubicación y cobertura válidas en SRID 4326.
 SELECT string_agg(nombre, ', ') INTO faltan FROM centro_distribucion
  WHERE ubicacion IS NULL OR cobertura IS NULL
     OR ST_SRID(ubicacion)<>4326 OR ST_SRID(cobertura)<>4326
     OR NOT ST_IsValid(ubicacion) OR NOT ST_IsValid(cobertura);
 IF faltan IS NOT NULL THEN RAISE EXCEPTION 'Centros sin ubicación/cobertura válida: %', faltan; END IF;

 -- 4. Todo destino está dentro del bbox de Santiago y cubierto por la cobertura de su propio centro.
 SELECT string_agg(p.codigo, ', ') INTO faltan FROM paquete p
  WHERE p.ubicacion_destino IS NOT NULL AND (
        ST_SRID(p.ubicacion_destino)<>4326
     OR NOT ST_Within(p.ubicacion_destino, ST_MakeEnvelope(-71.0,-33.8,-70.4,-33.2,4326)));
 IF faltan IS NOT NULL THEN RAISE EXCEPTION 'Destinos fuera del bbox de Santiago: %', faltan; END IF;

 SELECT string_agg(p.codigo, ', ') INTO faltan FROM paquete p
   JOIN centro_distribucion c ON c.id=p.centro_id
  WHERE p.ubicacion_destino IS NOT NULL AND NOT ST_Covers(c.cobertura, p.ubicacion_destino);
 IF faltan IS NOT NULL THEN RAISE EXCEPTION 'Destinos fuera de la cobertura de su centro: %', faltan; END IF;

 -- 5. Comunas oficiales cargadas, válidas, en SRID 4326, y cada destino cae en exactamente una.
 SELECT count(*) INTO n FROM comuna;
 IF n < 30 THEN RAISE EXCEPTION 'Se esperaban al menos 30 comunas, hay %', n; END IF;
 SELECT string_agg(nombre, ', ') INTO faltan FROM comuna
  WHERE ST_SRID(geom)<>4326 OR NOT ST_IsValid(geom) OR ST_IsEmpty(geom);
 IF faltan IS NOT NULL THEN RAISE EXCEPTION 'Comunas con geometría inválida: %', faltan; END IF;
 SELECT string_agg(p.codigo, ', ') INTO faltan FROM paquete p
  WHERE p.ubicacion_destino IS NOT NULL
    AND (SELECT count(*) FROM comuna c WHERE ST_Covers(c.geom, p.ubicacion_destino)) <> 1;
 IF faltan IS NOT NULL THEN RAISE EXCEPTION 'Destinos sin comuna única: %', faltan; END IF;

 SELECT count(*) INTO n FROM paquete WHERE ubicacion_destino IS NOT NULL;
 IF n = 0 THEN RAISE EXCEPTION 'No hay paquetes con ubicacion_destino'; END IF;
 RAISE NOTICE 'Aserciones espaciales aprobadas (% paquetes con destino)', n;
END $$;
\echo Pruebas espaciales aprobadas
