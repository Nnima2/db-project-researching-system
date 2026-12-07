-- ============================================================================
-- RDISE Logical Database Schema (Phase 2)
-- Target DBMS: PostgreSQL 14+
-- Notes:
--   * Derived attributes (review_readiness, pass_result) are intentionally
--     omitted from base tables and computed via queries/views.
--   * ON DELETE RESTRICT preserves historical audit records (Rule 17);
--     ON DELETE CASCADE is used only on tightly owned multivalued/subtype rows.
-- ============================================================================

-- 1. Core Organizational Entities
CREATE TABLE researcher (
    researcher_id VARCHAR(32)  NOT NULL,
    first_name    VARCHAR(100) NOT NULL,
    last_name     VARCHAR(100) NOT NULL,
    org_email     VARCHAR(255) NOT NULL,
    CONSTRAINT pk_researcher PRIMARY KEY (researcher_id),
    CONSTRAINT uq_researcher_org_email UNIQUE (org_email)
);

CREATE TABLE researcher_phone (
    researcher_id VARCHAR(32) NOT NULL,
    phone_number  VARCHAR(30) NOT NULL,
    CONSTRAINT pk_researcher_phone PRIMARY KEY (researcher_id, phone_number),
    CONSTRAINT fk_researcher_phone_researcher
        FOREIGN KEY (researcher_id)
        REFERENCES researcher (researcher_id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT
);

CREATE TABLE research_team (
    team_id        VARCHAR(32)  NOT NULL,
    team_name      VARCHAR(150) NOT NULL,
    activity_field VARCHAR(200) NOT NULL,
    CONSTRAINT pk_research_team PRIMARY KEY (team_id)
);

CREATE TABLE team_membership (
    team_id       VARCHAR(32)  NOT NULL,
    researcher_id VARCHAR(32)  NOT NULL,
    team_role     VARCHAR(100) NOT NULL,
    start_date    DATE         NOT NULL,
    CONSTRAINT pk_team_membership PRIMARY KEY (team_id, researcher_id),
    CONSTRAINT fk_team_membership_team
        FOREIGN KEY (team_id)
        REFERENCES research_team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_team_membership_researcher
        FOREIGN KEY (researcher_id)
        REFERENCES researcher (researcher_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE research_project (
    project_id         VARCHAR(32)  NOT NULL,
    title              VARCHAR(200) NOT NULL,
    goal               TEXT         NOT NULL,
    start_date         DATE         NOT NULL,
    planned_end_date   DATE         NULL,
    team_id            VARCHAR(32)  NOT NULL,
    scientific_lead_id VARCHAR(32)  NOT NULL,
    CONSTRAINT pk_research_project PRIMARY KEY (project_id),
    CONSTRAINT fk_research_project_team
        FOREIGN KEY (team_id)
        REFERENCES research_team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_research_project_scientific_lead
        FOREIGN KEY (scientific_lead_id)
        REFERENCES researcher (researcher_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    -- Rule 1: planned_end_date cannot precede start_date
    CONSTRAINT chk_research_project_dates
        CHECK (planned_end_date IS NULL OR planned_end_date >= start_date)
);

-- 2. Research Samples, Overlapping Subtypes (SW/HW), and Versions
CREATE TABLE research_sample (
    sample_id   VARCHAR(32)  NOT NULL,
    sample_name VARCHAR(200) NOT NULL,
    usage_desc  TEXT         NOT NULL,
    project_id  VARCHAR(32)  NOT NULL,
    CONSTRAINT pk_research_sample PRIMARY KEY (sample_id),
    CONSTRAINT fk_research_sample_project
        FOREIGN KEY (project_id)
        REFERENCES research_project (project_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

-- Overlapping subtype (1+n mapping): supports SW-only, HW-only, and hybrid samples
CREATE TABLE sample_sw_aspect (
    sample_id VARCHAR(32)  NOT NULL,
    repo_url  VARCHAR(500) NOT NULL,
    CONSTRAINT pk_sample_sw_aspect PRIMARY KEY (sample_id),
    CONSTRAINT fk_sample_sw_aspect_sample
        FOREIGN KEY (sample_id)
        REFERENCES research_sample (sample_id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT
);

CREATE TABLE sample_hw_aspect (
    sample_id    VARCHAR(32) NOT NULL,
    hw_unit_id   VARCHAR(64) NOT NULL,
    hw_unit_desc TEXT        NOT NULL,
    CONSTRAINT pk_sample_hw_aspect PRIMARY KEY (sample_id),
    CONSTRAINT uq_sample_hw_aspect_unit_id UNIQUE (hw_unit_id),
    CONSTRAINT fk_sample_hw_aspect_sample
        FOREIGN KEY (sample_id)
        REFERENCES research_sample (sample_id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT
);

-- Weak entity: version_number is unique within its owning sample_id
CREATE TABLE sample_version (
    sample_id      VARCHAR(32)  NOT NULL,
    version_number INTEGER      NOT NULL,
    recorded_at    TIMESTAMPTZ  NOT NULL,
    package_url    VARCHAR(500) NOT NULL,
    change_summary TEXT         NOT NULL,
    creator_id     VARCHAR(32)  NOT NULL,
    CONSTRAINT pk_sample_version PRIMARY KEY (sample_id, version_number),
    CONSTRAINT fk_sample_version_sample
        FOREIGN KEY (sample_id)
        REFERENCES research_sample (sample_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_sample_version_creator
        FOREIGN KEY (creator_id)
        REFERENCES researcher (researcher_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    -- Rule 4: version_number must be a positive integer (>= 1)
    CONSTRAINT chk_sample_version_num_positive
        CHECK (version_number >= 1)
);

CREATE TABLE version_sw_spec (
    sample_id      VARCHAR(32)  NOT NULL,
    version_number INTEGER      NOT NULL,
    primary_lang   VARCHAR(100) NOT NULL,
    build_run_tool VARCHAR(150) NOT NULL,
    os_name        VARCHAR(100) NOT NULL,
    target_arch    VARCHAR(100) NOT NULL,
    CONSTRAINT pk_version_sw_spec PRIMARY KEY (sample_id, version_number),
    CONSTRAINT fk_version_sw_spec_version
        FOREIGN KEY (sample_id, version_number)
        REFERENCES sample_version (sample_id, version_number)
        ON DELETE CASCADE
        ON UPDATE RESTRICT
);

CREATE TABLE version_hw_spec (
    sample_id      VARCHAR(32) NOT NULL,
    version_number INTEGER     NOT NULL,
    hw_config      TEXT        NOT NULL,
    CONSTRAINT pk_version_hw_spec PRIMARY KEY (sample_id, version_number),
    CONSTRAINT fk_version_hw_spec_version
        FOREIGN KEY (sample_id, version_number)
        REFERENCES sample_version (sample_id, version_number)
        ON DELETE CASCADE
        ON UPDATE RESTRICT
);

-- 3. Datasets, Dataset Versions, Test Methods, and Metrics
CREATE TABLE dataset (
    dataset_id     VARCHAR(32)  NOT NULL,
    dataset_name   VARCHAR(200) NOT NULL,
    content_type   VARCHAR(100) NOT NULL,
    dataset_desc   TEXT         NOT NULL,
    responsible_id VARCHAR(32)  NOT NULL,
    CONSTRAINT pk_dataset PRIMARY KEY (dataset_id),
    CONSTRAINT fk_dataset_responsible
        FOREIGN KEY (responsible_id)
        REFERENCES researcher (researcher_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

-- Weak entity: version_number is unique within its owning dataset_id
CREATE TABLE dataset_version (
    dataset_id     VARCHAR(32)  NOT NULL,
    version_number INTEGER      NOT NULL,
    recorded_at    TIMESTAMPTZ  NOT NULL,
    record_count   BIGINT       NOT NULL,
    files_path     VARCHAR(500) NOT NULL,
    CONSTRAINT pk_dataset_version PRIMARY KEY (dataset_id, version_number),
    CONSTRAINT fk_dataset_version_dataset
        FOREIGN KEY (dataset_id)
        REFERENCES dataset (dataset_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    -- Rule 4: version_number >= 1 and record_count > 0
    CONSTRAINT chk_dataset_version_num_positive
        CHECK (version_number >= 1),
    CONSTRAINT chk_dataset_version_record_count
        CHECK (record_count > 0)
);

CREATE TABLE test_method (
    method_id               VARCHAR(32)  NOT NULL,
    method_title            VARCHAR(200) NOT NULL,
    tested_aspect           VARCHAR(20)  NOT NULL,
    instructions            TEXT         NOT NULL,
    input_dataset_id        VARCHAR(32)  NULL,
    input_ds_version_number INTEGER      NULL,
    CONSTRAINT pk_test_method PRIMARY KEY (method_id),
    CONSTRAINT fk_test_method_input_dataset_version
        FOREIGN KEY (input_dataset_id, input_ds_version_number)
        REFERENCES dataset_version (dataset_id, version_number)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    -- Rule 8: tested_aspect is either software or physical
    CONSTRAINT chk_test_method_aspect
        CHECK (tested_aspect IN ('software', 'physical')),
    -- Composite nullable FK must be either both NULL or both NOT NULL
    CONSTRAINT chk_test_method_input_ds_pair
        CHECK (
            (input_dataset_id IS NULL AND input_ds_version_number IS NULL)
            OR (input_dataset_id IS NOT NULL AND input_ds_version_number IS NOT NULL)
        )
);

CREATE TABLE metric (
    metric_id      VARCHAR(32)  NOT NULL,
    metric_name    VARCHAR(150) NOT NULL,
    unit           VARCHAR(50)  NOT NULL,
    numeric_type   VARCHAR(20)  NOT NULL,
    allowed_domain VARCHAR(200) NOT NULL,
    CONSTRAINT pk_metric PRIMARY KEY (metric_id),
    -- Rule 11: metric numeric type is either integer or decimal
    CONSTRAINT chk_metric_numeric_type
        CHECK (numeric_type IN ('integer', 'decimal'))
);

CREATE TABLE method_metric (
    method_id   VARCHAR(32) NOT NULL,
    metric_id   VARCHAR(32) NOT NULL,
    is_required BOOLEAN     NOT NULL,
    min_pass    NUMERIC     NULL,
    max_pass    NUMERIC     NULL,
    CONSTRAINT pk_method_metric PRIMARY KEY (method_id, metric_id),
    CONSTRAINT fk_method_metric_method
        FOREIGN KEY (method_id)
        REFERENCES test_method (method_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_method_metric_metric
        FOREIGN KEY (metric_id)
        REFERENCES metric (metric_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    -- Rule 9: at least one pass bound must be specified and min_pass <= max_pass
    CONSTRAINT chk_method_metric_bound_present
        CHECK (min_pass IS NOT NULL OR max_pass IS NOT NULL),
    CONSTRAINT chk_method_metric_bound_order
        CHECK (min_pass IS NULL OR max_pass IS NULL OR min_pass <= max_pass)
);

-- 4. Assigned Test Methods (Converted Aggregation), Executions, and Equipment
CREATE TABLE version_test_method (
    sample_id      VARCHAR(32) NOT NULL,
    version_number INTEGER     NOT NULL,
    method_id      VARCHAR(32) NOT NULL,
    CONSTRAINT pk_version_test_method PRIMARY KEY (sample_id, version_number, method_id),
    CONSTRAINT fk_version_test_method_version
        FOREIGN KEY (sample_id, version_number)
        REFERENCES sample_version (sample_id, version_number)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_version_test_method_method
        FOREIGN KEY (method_id)
        REFERENCES test_method (method_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE test_execution (
    execution_id   BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL,
    sample_id      VARCHAR(32) NOT NULL,
    version_number INTEGER     NOT NULL,
    method_id      VARCHAR(32) NOT NULL,
    executor_id    VARCHAR(32) NOT NULL,
    started_at     TIMESTAMPTZ NOT NULL,
    ended_at       TIMESTAMPTZ NULL,
    exec_status    VARCHAR(20) NOT NULL,
    notes          TEXT        NULL,
    CONSTRAINT pk_test_execution PRIMARY KEY (execution_id),
    -- References aggregation table to guarantee method was assigned to that version
    CONSTRAINT fk_test_execution_version_method
        FOREIGN KEY (sample_id, version_number, method_id)
        REFERENCES version_test_method (sample_id, version_number, method_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_test_execution_executor
        FOREIGN KEY (executor_id)
        REFERENCES researcher (researcher_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT chk_test_execution_id_positive
        CHECK (execution_id > 0),
    -- Rule 10: status domain and ended_at consistency with started_at
    CONSTRAINT chk_test_execution_status_time
        CHECK (
            (exec_status = 'running' AND ended_at IS NULL)
            OR (exec_status IN ('completed', 'cancelled') AND ended_at IS NOT NULL AND ended_at >= started_at)
        )
);

CREATE TABLE execution_measurement (
    execution_id   BIGINT      NOT NULL,
    metric_id      VARCHAR(32) NOT NULL,
    measured_value NUMERIC     NOT NULL,
    CONSTRAINT pk_execution_measurement PRIMARY KEY (execution_id, metric_id),
    CONSTRAINT fk_execution_measurement_execution
        FOREIGN KEY (execution_id)
        REFERENCES test_execution (execution_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_execution_measurement_metric
        FOREIGN KEY (metric_id)
        REFERENCES metric (metric_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE lab_equipment (
    equipment_id   VARCHAR(32)  NOT NULL,
    equipment_name VARCHAR(150) NOT NULL,
    equipment_type VARCHAR(100) NOT NULL,
    location       VARCHAR(200) NOT NULL,
    CONSTRAINT pk_lab_equipment PRIMARY KEY (equipment_id)
);

CREATE TABLE execution_equipment (
    execution_id BIGINT      NOT NULL,
    equipment_id VARCHAR(32) NOT NULL,
    CONSTRAINT pk_execution_equipment PRIMARY KEY (execution_id, equipment_id),
    CONSTRAINT fk_execution_equipment_execution
        FOREIGN KEY (execution_id)
        REFERENCES test_execution (execution_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_execution_equipment_equipment
        FOREIGN KEY (equipment_id)
        REFERENCES lab_equipment (equipment_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

-- 5. Reviews, Decision Evidence, and Issue Reports
CREATE TABLE review (
    review_id       VARCHAR(32) NOT NULL,
    sample_id       VARCHAR(32) NOT NULL,
    version_number  INTEGER     NOT NULL,
    reviewer_id     VARCHAR(32) NOT NULL,
    reviewed_at     TIMESTAMPTZ NOT NULL,
    decision_result VARCHAR(50) NOT NULL,
    reviewer_note   TEXT        NOT NULL,
    CONSTRAINT pk_review PRIMARY KEY (review_id),
    CONSTRAINT fk_review_sample_version
        FOREIGN KEY (sample_id, version_number)
        REFERENCES sample_version (sample_id, version_number)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_review_reviewer
        FOREIGN KEY (reviewer_id)
        REFERENCES researcher (researcher_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT chk_review_decision_nonempty
        CHECK (btrim(decision_result) <> '')
);

CREATE TABLE review_evidence (
    review_id    VARCHAR(32) NOT NULL,
    execution_id BIGINT      NOT NULL,
    CONSTRAINT pk_review_evidence PRIMARY KEY (review_id, execution_id),
    CONSTRAINT fk_review_evidence_review
        FOREIGN KEY (review_id)
        REFERENCES review (review_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_review_evidence_execution
        FOREIGN KEY (execution_id)
        REFERENCES test_execution (execution_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE issue_report (
    issue_id           VARCHAR(32)  NOT NULL,
    sample_id          VARCHAR(32)  NOT NULL,
    version_number     INTEGER      NOT NULL,
    fix_version_number INTEGER      NULL,
    execution_id       BIGINT       NULL,
    reporter_id        VARCHAR(32)  NOT NULL,
    closer_id          VARCHAR(32)  NULL,
    issue_title        VARCHAR(200) NOT NULL,
    issue_desc         TEXT         NOT NULL,
    reported_at        TIMESTAMPTZ  NOT NULL,
    issue_status       VARCHAR(20)  NOT NULL,
    closed_at          TIMESTAMPTZ  NULL,
    closing_note       TEXT         NULL,
    CONSTRAINT pk_issue_report PRIMARY KEY (issue_id),
    CONSTRAINT fk_issue_report_reported_version
        FOREIGN KEY (sample_id, version_number)
        REFERENCES sample_version (sample_id, version_number)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    -- Rule 13: shares sample_id (MATCH SIMPLE) so fix version belongs to same sample
    CONSTRAINT fk_issue_report_fix_version
        FOREIGN KEY (sample_id, fix_version_number)
        REFERENCES sample_version (sample_id, version_number)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_issue_report_execution
        FOREIGN KEY (execution_id)
        REFERENCES test_execution (execution_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_issue_report_reporter
        FOREIGN KEY (reporter_id)
        REFERENCES researcher (researcher_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_issue_report_closer
        FOREIGN KEY (closer_id)
        REFERENCES researcher (researcher_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    -- Rule 13: fix_version_number must be strictly greater than reported version_number
    CONSTRAINT chk_issue_report_fix_version_gt
        CHECK (fix_version_number IS NULL OR fix_version_number > version_number),
    -- Rule 14: open issues have no closing metadata; closed issues require all closing fields and closed_at >= reported_at
    CONSTRAINT chk_issue_report_status_closing
        CHECK (
            (issue_status = 'open' AND closer_id IS NULL AND closed_at IS NULL AND closing_note IS NULL)
            OR (issue_status = 'closed' AND closer_id IS NOT NULL AND closed_at IS NOT NULL AND closing_note IS NOT NULL AND closed_at >= reported_at)
        )
);
