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
         now() + r.dias * interval '1 day',cli[1 + n % 2],c.id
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

