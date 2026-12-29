-- Failed deliveries per comuna. Runs after the seed so the view starts with data.
BEGIN;
-- Cada asignación fallida cuenta una vez, incluso si el paquete se entrega más tarde.
-- ST_Covers incluye las fronteras. El menor ID resuelve bordes compartidos y solapes.
CREATE MATERIALIZED VIEW entregas_fallidas_por_comuna AS
WITH conteo AS (
    SELECT sector.id AS comuna_id, count(*) AS intentos
    FROM ruta_paquete rp
    LEFT JOIN LATERAL (
        SELECT c.id FROM comuna c
        WHERE ST_Covers(c.limite, rp.posicion_intento)
        ORDER BY c.id LIMIT 1
    ) sector ON true
    WHERE rp.resultado = 'Fallido'
    GROUP BY sector.id
)
SELECT c.id AS comuna_id, c.nombre, c.limite, coalesce(f.intentos, 0) AS intentos_fallidos,
       statement_timestamp() AS actualizado_en
FROM comuna c LEFT JOIN conteo f ON f.comuna_id = c.id
UNION ALL
-- Una fila adicional contabiliza GPS ausentes o fuera de las comunas del mapa.
SELECT NULL, NULL, NULL, coalesce((SELECT intentos FROM conteo WHERE comuna_id IS NULL), 0),
       statement_timestamp();

-- Required by REFRESH MATERIALIZED VIEW CONCURRENTLY.
CREATE UNIQUE INDEX idx_fallidas_comuna ON entregas_fallidas_por_comuna (comuna_id);
COMMIT;
