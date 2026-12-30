SET search_path TO rdise, public;

CREATE OR REPLACE FUNCTION rdise.fn_run_passed(p_run_id bigint)
RETURNS boolean
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_method_id text;
    v_status    text;
    v_req_count integer;
    v_bad_count integer;
BEGIN
    IF p_run_id IS NULL THEN
        RAISE EXCEPTION 'p_run_id cannot be NULL';
    END IF;

    SELECT tr.method_id, tr.status
    INTO v_method_id, v_status
    FROM rdise.test_run AS tr
    WHERE tr.run_id = p_run_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'test_run % does not exist', p_run_id;
    END IF;

    IF v_status IN ('running', 'cancelled') THEN
        RETURN NULL;
    END IF;

    SELECT COUNT(*)
    INTO v_req_count
    FROM rdise.method_metric AS mm
    WHERE mm.method_id = v_method_id
      AND mm.is_required = TRUE;

    IF v_req_count = 0 THEN
        RETURN FALSE;
    END IF;

    SELECT COUNT(*)
    INTO v_bad_count
    FROM rdise.method_metric AS mm
    JOIN rdise.metric AS m
        ON m.metric_id = mm.metric_id
    LEFT JOIN rdise.measurement AS meas
        ON meas.run_id = p_run_id
       AND meas.metric_id = mm.metric_id
    WHERE mm.method_id = v_method_id
      AND mm.is_required = TRUE
      AND (
          meas.value IS NULL
          OR meas.value <= '-Infinity'::numeric
          OR meas.value >= 'Infinity'::numeric
          OR (m.numeric_kind = 'integer' AND meas.value <> trunc(meas.value))
          OR (m.domain_min IS NOT NULL AND meas.value < m.domain_min)
          OR (m.domain_max IS NOT NULL AND meas.value > m.domain_max)
          OR (mm.accept_min IS NOT NULL AND meas.value < mm.accept_min)
          OR (mm.accept_max IS NOT NULL AND meas.value > mm.accept_max)
      );

    RETURN v_bad_count = 0;
END;
$$;

CREATE OR REPLACE VIEW rdise.v_run_results AS
SELECT
    tr.run_id,
    tr.prototype_id,
    tr.version_no,
    tr.method_id,
    tr.executed_by,
    tr.started_at,
    tr.ended_at,
    tr.status,
    COUNT(mm.metric_id) AS required_count,
    COUNT(meas.metric_id) AS recorded_required_count,
    rdise.fn_run_passed(tr.run_id) AS passed
FROM rdise.test_run AS tr
LEFT JOIN rdise.method_metric AS mm
    ON mm.method_id = tr.method_id
   AND mm.is_required = TRUE
LEFT JOIN rdise.measurement AS meas
    ON meas.run_id = tr.run_id
   AND meas.metric_id = mm.metric_id
GROUP BY
    tr.run_id,
    tr.prototype_id,
    tr.version_no,
    tr.method_id,
    tr.executed_by,
    tr.started_at,
    tr.ended_at,
    tr.status;

-- ============================================================================
-- V02: خلاصه وضعیت پروژه ها
-- ============================================================================
CREATE OR REPLACE VIEW rdise.v_project_summary AS
WITH proto_counts AS (
    SELECT
        project_id,
        COUNT(*) AS prototype_count
    FROM rdise.prototype
    GROUP BY project_id
),
version_counts AS (
    SELECT
        pr.project_id,
        COUNT(*) AS version_count
    FROM rdise.prototype AS pr
    JOIN rdise.prototype_version AS pv
        ON pv.prototype_id = pr.prototype_id
    GROUP BY pr.project_id
),
run_counts AS (
    SELECT
        pr.project_id,
        COUNT(*) FILTER (WHERE vr.status = 'completed') AS completed_run_count,
        COUNT(*) FILTER (WHERE vr.passed IS TRUE) AS passed_run_count
    FROM rdise.prototype AS pr
    JOIN rdise.v_run_results AS vr
        ON vr.prototype_id = pr.prototype_id
    GROUP BY pr.project_id
),
open_issue_counts AS (
    SELECT
        pr.project_id,
        COUNT(*) AS open_issue_count
    FROM rdise.prototype AS pr
    JOIN rdise.issue AS i
        ON i.prototype_id = pr.prototype_id
    WHERE i.status = 'open'
    GROUP BY pr.project_id
)
SELECT
    p.project_id,
    p.title AS project_title,
    COALESCE(pc.prototype_count, 0) AS prototype_count,
    COALESCE(vc.version_count, 0) AS version_count,
    COALESCE(rc.completed_run_count, 0) AS completed_run_count,
    COALESCE(rc.passed_run_count, 0) AS passed_run_count,
    COALESCE(ic.open_issue_count, 0) AS open_issue_count
FROM rdise.project AS p
LEFT JOIN proto_counts AS pc
    ON pc.project_id = p.project_id
LEFT JOIN version_counts AS vc
    ON vc.project_id = p.project_id
LEFT JOIN run_counts AS rc
    ON rc.project_id = p.project_id
LEFT JOIN open_issue_counts AS ic
    ON ic.project_id = p.project_id;


-- ============================================================================
-- P01: نهایی کردن اجرای آزمون
-- ============================================================================
CREATE OR REPLACE PROCEDURE rdise.sp_finalize_run(
    p_run_id bigint,
    p_final_status text,
    p_ended_at timestamp without time zone
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_method_id  text;
    v_status     text;
    v_started_at timestamp without time zone;
    v_req_count  integer;
    v_bad_count  integer;
BEGIN
    IF p_run_id IS NULL THEN
        RAISE EXCEPTION 'p_run_id cannot be NULL';
    END IF;

    IF p_final_status IS NULL THEN
        RAISE EXCEPTION 'p_final_status cannot be NULL';
    END IF;

    IF p_ended_at IS NULL THEN
        RAISE EXCEPTION 'p_ended_at cannot be NULL';
    END IF;

    IF p_final_status NOT IN ('completed', 'cancelled') THEN
        RAISE EXCEPTION 'Invalid final status: %. Allowed values are completed or cancelled', p_final_status;
    END IF;

    IF NOT isfinite(p_ended_at) THEN
        RAISE EXCEPTION 'p_ended_at must be a finite timestamp';
    END IF;

    IF p_ended_at <> date_trunc('minute', p_ended_at) THEN
        RAISE EXCEPTION 'p_ended_at must have minute precision (seconds must be zero)';
    END IF;

    SELECT tr.method_id, tr.status, tr.started_at
    INTO v_method_id, v_status, v_started_at
    FROM rdise.test_run AS tr
    WHERE tr.run_id = p_run_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'test_run % does not exist', p_run_id;
    END IF;

    IF v_status <> 'running' THEN
        RAISE EXCEPTION 'test_run % cannot be finalized because its current status is %', p_run_id, v_status;
    END IF;

    IF p_ended_at < v_started_at THEN
        RAISE EXCEPTION 'p_ended_at (%) cannot be earlier than started_at (%)', p_ended_at, v_started_at;
    END IF;

    IF p_final_status = 'completed' THEN
        SELECT COUNT(*)
        INTO v_req_count
        FROM rdise.method_metric AS mm
        WHERE mm.method_id = v_method_id
          AND mm.is_required = TRUE;

        IF v_req_count = 0 THEN
            RAISE EXCEPTION 'Method % has no required metrics; run % cannot be completed', v_method_id, p_run_id;
        END IF;

        SELECT COUNT(*)
        INTO v_bad_count
        FROM rdise.method_metric AS mm
        JOIN rdise.metric AS m
            ON m.metric_id = mm.metric_id
        LEFT JOIN rdise.measurement AS meas
            ON meas.run_id = p_run_id
           AND meas.metric_id = mm.metric_id
        WHERE mm.method_id = v_method_id
          AND mm.is_required = TRUE
          AND (
              meas.value IS NULL
              OR meas.value = 'NaN'::numeric
              OR meas.value <= '-Infinity'::numeric
              OR meas.value >= 'Infinity'::numeric
              OR (m.numeric_kind = 'integer' AND meas.value <> trunc(meas.value))
              OR (m.domain_min IS NOT NULL AND meas.value < m.domain_min)
              OR (m.domain_max IS NOT NULL AND meas.value > m.domain_max)
          );

        IF v_bad_count > 0 THEN
            RAISE EXCEPTION 'Run % has missing or invalid required measurements and cannot be completed', p_run_id;
        END IF;
    END IF;

    UPDATE rdise.test_run
    SET status = p_final_status,
        ended_at = p_ended_at
    WHERE run_id = p_run_id;
END;
$$;


-- ============================================================================
-- T01: تابع پشتیبان و رهانا برای کنترل و حفاظت از جدول measurement
-- ============================================================================
CREATE OR REPLACE FUNCTION rdise.fn_trg_measurement_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_method_id    text;
    v_status       text;
    v_numeric_kind text;
    v_domain_min   numeric;
    v_domain_max   numeric;
    v_metric_ok    boolean;
BEGIN
    -- 1. کنترل عملیات حذف
    IF TG_OP = 'DELETE' THEN
        SELECT tr.status
        INTO v_status
        FROM rdise.test_run AS tr
        WHERE tr.run_id = OLD.run_id;

        IF NOT FOUND OR v_status <> 'running' THEN
            RAISE EXCEPTION 'Cannot delete measurement for run % because its status is %', OLD.run_id, COALESCE(v_status, 'unknown');
        END IF;

        RETURN OLD;
    END IF;

    -- 2. در ویرایش، شناسه اجرا و شناسه معیار نباید تغییر کنند
    IF TG_OP = 'UPDATE' THEN
        IF NEW.run_id IS DISTINCT FROM OLD.run_id OR NEW.metric_id IS DISTINCT FROM OLD.metric_id THEN
            RAISE EXCEPTION 'Cannot change run_id or metric_id on measurement; only value may be updated';
        END IF;
    END IF;

    -- 3. بررسی وجود اجرا و وضعیت running برای INSERT و UPDATE
    SELECT tr.method_id, tr.status
    INTO v_method_id, v_status
    FROM rdise.test_run AS tr
    WHERE tr.run_id = NEW.run_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'test_run % does not exist', NEW.run_id;
    END IF;

    IF v_status <> 'running' THEN
        RAISE EXCEPTION 'Cannot % measurement for run % because its status is %', TG_OP, NEW.run_id, v_status;
    END IF;

    -- 4. بررسی تعلق معیار به روش آزمون همین اجرا
    SELECT EXISTS (
        SELECT 1
        FROM rdise.method_metric AS mm
        WHERE mm.method_id = v_method_id
          AND mm.metric_id = NEW.metric_id
    )
    INTO v_metric_ok;

    IF NOT v_metric_ok THEN
        RAISE EXCEPTION 'Metric % is not defined for method % of run %', NEW.metric_id, v_method_id, NEW.run_id;
    END IF;

    -- 5. بررسی متناهی بودن مقدار
    IF NEW.value IS NULL
       OR NEW.value = 'NaN'::numeric
       OR NEW.value <= '-Infinity'::numeric
       OR NEW.value >= 'Infinity'::numeric THEN
        RAISE EXCEPTION 'Measurement value must be a finite number';
    END IF;

    -- 6. بررسی نوع عددی و دامنه مجاز معیار
    SELECT m.numeric_kind, m.domain_min, m.domain_max
    INTO v_numeric_kind, v_domain_min, v_domain_max
    FROM rdise.metric AS m
    WHERE m.metric_id = NEW.metric_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Metric % does not exist', NEW.metric_id;
    END IF;

    IF v_numeric_kind = 'integer' AND NEW.value <> trunc(NEW.value) THEN
        RAISE EXCEPTION 'Metric % requires an integer value, got %', NEW.metric_id, NEW.value;
    END IF;

    IF (v_domain_min IS NOT NULL AND NEW.value < v_domain_min)
       OR (v_domain_max IS NOT NULL AND NEW.value > v_domain_max) THEN
        RAISE EXCEPTION 'Value % is outside allowed domain [%, %] for metric %',
            NEW.value, v_domain_min, v_domain_max, NEW.metric_id;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_measurement_guard ON rdise.measurement;

CREATE TRIGGER trg_measurement_guard
BEFORE INSERT OR UPDATE OR DELETE ON rdise.measurement
FOR EACH ROW
EXECUTE FUNCTION rdise.fn_trg_measurement_guard();