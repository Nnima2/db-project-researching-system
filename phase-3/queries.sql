SET search_path TO rdise, public;

-- ============================================================================
-- Q01: فهرست پروژه ها، تیم مسئول و مسئول علمی
-- ============================================================================
SELECT
    p.project_id,
    p.title AS project_title,
    t.team_id,
    t.name AS team_name,
    p.scientific_lead_id,
    r.first_name,
    r.last_name
FROM rdise.project AS p
JOIN rdise.team AS t
    ON t.team_id = p.team_id
JOIN rdise.researcher AS r
    ON r.researcher_id = p.scientific_lead_id
ORDER BY
    p.project_id ASC;

-- ============================================================================
-- Q02: تعداد کل اجراها و تعداد اجراها به تفکیک وضعیت برای هر نسخه
-- ============================================================================
SELECT
    pv.prototype_id,
    pv.version_no,
    COUNT(tr.run_id) AS total_runs,
    COUNT(tr.run_id) FILTER (WHERE tr.status = 'completed') AS completed_runs,
    COUNT(tr.run_id) FILTER (WHERE tr.status = 'running') AS running_runs,
    COUNT(tr.run_id) FILTER (WHERE tr.status = 'cancelled') AS cancelled_runs
FROM rdise.prototype_version AS pv
LEFT JOIN rdise.test_run AS tr
    ON tr.prototype_id = pv.prototype_id
   AND tr.version_no = pv.version_no
GROUP BY
    pv.prototype_id,
    pv.version_no
ORDER BY
    pv.prototype_id ASC,
    pv.version_no ASC;

-- ============================================================================
-- Q03: اندازه گیری های الزامی ثبت نشده در اجراهای running و cancelled
-- ============================================================================
SELECT
    tr.run_id,
    tr.prototype_id,
    tr.version_no,
    tr.method_id,
    mm.metric_id,
    m.name AS metric_name
FROM rdise.test_run AS tr
JOIN rdise.method_metric AS mm
    ON mm.method_id = tr.method_id
JOIN rdise.metric AS m
    ON m.metric_id = mm.metric_id
WHERE tr.status IN ('running', 'cancelled')
  AND mm.is_required = TRUE
  AND NOT EXISTS (
      SELECT 1
      FROM rdise.measurement AS meas
      WHERE meas.run_id = tr.run_id
        AND meas.metric_id = mm.metric_id
  )
ORDER BY
    tr.run_id ASC,
    mm.metric_id ASC;

-- ============================================================================
-- Q04: گزارش آماری معیارهای الزامی در اجراهای تکمیل شده (حداقل 2 خارج از حد)
-- ============================================================================
SELECT
    mm.method_id,
    mm.metric_id,
    COUNT(tr.run_id) AS completed_run_count,
    COUNT(tr.run_id) FILTER (
        WHERE (mm.accept_min IS NOT NULL AND meas.value < mm.accept_min)
           OR (mm.accept_max IS NOT NULL AND meas.value > mm.accept_max)
    ) AS out_of_bounds_count,
    AVG(meas.value) AS average_value,
    mm.accept_min,
    mm.accept_max
FROM rdise.test_run AS tr
JOIN rdise.method_metric AS mm
    ON mm.method_id = tr.method_id
JOIN rdise.measurement AS meas
    ON meas.run_id = tr.run_id
   AND meas.metric_id = mm.metric_id
WHERE tr.status = 'completed'
  AND mm.is_required = TRUE
GROUP BY
    mm.method_id,
    mm.metric_id,
    mm.accept_min,
    mm.accept_max
HAVING COUNT(tr.run_id) FILTER (
    WHERE (mm.accept_min IS NOT NULL AND meas.value < mm.accept_min)
       OR (mm.accept_max IS NOT NULL AND meas.value > mm.accept_max)
) >= 2
ORDER BY
    mm.method_id ASC,
    mm.metric_id ASC;

-- ============================================================================
-- Q05: مقایسه مقدار معیار M02 در اجراهای پیاپی تکمیل شده
-- ============================================================================
WITH m02_runs AS (
    SELECT
        tr.prototype_id,
        tr.version_no,
        tr.method_id,
        tr.run_id,
        tr.ended_at,
        meas.value AS current_value,
        LAG(tr.run_id) OVER (
            PARTITION BY tr.prototype_id, tr.version_no, tr.method_id
            ORDER BY tr.ended_at ASC, tr.run_id ASC
        ) AS previous_run_id,
        LAG(meas.value) OVER (
            PARTITION BY tr.prototype_id, tr.version_no, tr.method_id
            ORDER BY tr.ended_at ASC, tr.run_id ASC
        ) AS previous_value
    FROM rdise.test_run AS tr
    JOIN rdise.measurement AS meas
        ON meas.run_id = tr.run_id
    WHERE tr.status = 'completed'
      AND meas.metric_id = 'M02'
)
SELECT
    prototype_id,
    version_no,
    method_id,
    run_id,
    ended_at,
    current_value,
    previous_run_id,
    previous_value,
    current_value - previous_value AS value_change
FROM m02_runs
ORDER BY
    prototype_id ASC,
    version_no ASC,
    method_id ASC,
    ended_at ASC,
    run_id ASC;