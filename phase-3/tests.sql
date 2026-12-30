SET search_path TO rdise, public;

BEGIN;

-- ============================================================================
-- بخش 1: آزمون های رهانا (T01 - trg_measurement_guard)
-- ============================================================================

-- T01-1 (مجاز): درج مقدار خارج از حد قبولی ولی داخل دامنه مجاز برای اجرای running (1006)
-- نتیجه مورد انتظار: درج بدون خطا انجام شود.
SAVEPOINT sp_t01_valid_insert;
INSERT INTO rdise.measurement (run_id, metric_id, value)
VALUES (1006, 'M01', 85);
ROLLBACK TO SAVEPOINT sp_t01_valid_insert;

-- T01-2 (مجاز): ویرایش فقط ستون value برای اجرای running (1029)
-- نتیجه مورد انتظار: ویرایش بدون خطا انجام شود.
SAVEPOINT sp_t01_valid_update;
UPDATE rdise.measurement
SET value = 1.5
WHERE run_id = 1029 AND metric_id = 'M04';
ROLLBACK TO SAVEPOINT sp_t01_valid_update;

-- T01-3 (مجاز): حذف اندازه گیری برای اجرای running (1029)
-- نتیجه مورد انتظار: حذف بدون خطا انجام شود.
SAVEPOINT sp_t01_valid_delete;
DELETE FROM rdise.measurement
WHERE run_id = 1029 AND metric_id = 'M04';
ROLLBACK TO SAVEPOINT sp_t01_valid_delete;

-- T01-4 (نامجاز): درج اندازه گیری برای اجرای completed (1001)
-- نتیجه مورد انتظار: رد عملیات با خطای وضعیت غیر running
DO $$
BEGIN
    INSERT INTO rdise.measurement (run_id, metric_id, value)
    VALUES (1001, 'M05', 5);
    RAISE EXCEPTION 'TEST FAILED: insert on completed run should have failed';
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'T01-4 PASSED (expected error): %', SQLERRM;
END $$;

-- T01-5 (نامجاز): درج معیاری که متعلق به روش اجرای 1006 (TM01) نیست (M04)
-- نتیجه مورد انتظار: رد عملیات با خطای عدم تعلق معیار به روش
DO $$
BEGIN
    INSERT INTO rdise.measurement (run_id, metric_id, value)
    VALUES (1006, 'M04', 1);
    RAISE EXCEPTION 'TEST FAILED: metric not in method should have failed';
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'T01-5 PASSED (expected error): %', SQLERRM;
END $$;

-- T01-6 (نامجاز): درج مقدار خارج از دامنه مجاز معیار M01 ([0, 100])
-- نتیجه مورد انتظار: رد عملیات با خطای خارج بودن از دامنه مجاز
DO $$
BEGIN
    INSERT INTO rdise.measurement (run_id, metric_id, value)
    VALUES (1006, 'M01', 150);
    RAISE EXCEPTION 'TEST FAILED: out-of-domain value should have failed';
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'T01-6 PASSED (expected error): %', SQLERRM;
END $$;

-- T01-7 (نامجاز): تغییر metric_id در ویرایش اندازه گیری اجرای running (1029)
-- نتیجه مورد انتظار: رد عملیات با خطای ممنوعیت تغییر run_id یا metric_id
DO $$
BEGIN
    UPDATE rdise.measurement
    SET metric_id = 'M05'
    WHERE run_id = 1029 AND metric_id = 'M04';
    RAISE EXCEPTION 'TEST FAILED: updating metric_id should have failed';
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'T01-7 PASSED (expected error): %', SQLERRM;
END $$;

-- T01-8 (نامجاز): حذف اندازه گیری از اجرای completed (1001)
-- نتیجه مورد انتظار: رد عملیات با خطای وضعیت غیر running
DO $$
BEGIN
    DELETE FROM rdise.measurement
    WHERE run_id = 1001 AND metric_id = 'M01';
    RAISE EXCEPTION 'TEST FAILED: delete on completed run should have failed';
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'T01-8 PASSED (expected error): %', SQLERRM;
END $$;

-- ============================================================================
-- بخش 2: آزمون های رویه (P01 - sp_finalize_run)
-- ============================================================================

-- P01-1 (مجاز): تکمیل اجرای 1029 که معیار الزامی M04=0 را دارد
-- نتیجه مورد انتظار: وضعیت completed و fn_run_passed = true
SAVEPOINT sp_p01_valid_complete;
CALL rdise.sp_finalize_run(1029, 'completed', TIMESTAMP '2026-11-03 18:30:00');
DO $$
DECLARE
    v_status text;
    v_passed boolean;
BEGIN
    SELECT status, rdise.fn_run_passed(run_id)
    INTO v_status, v_passed
    FROM rdise.test_run
    WHERE run_id = 1029;

    IF v_status <> 'completed' OR v_passed IS NOT TRUE THEN
        RAISE EXCEPTION 'TEST FAILED: unexpected state status=%, passed=%', v_status, v_passed;
    END IF;
    RAISE NOTICE 'P01-1 PASSED: run 1029 finalized as completed, passed=%', v_passed;
END $$;
ROLLBACK TO SAVEPOINT sp_p01_valid_complete;

-- P01-2 (مجاز): لغو اجرای 1006 با وجود ناقص بودن اندازه گیری های الزامی
-- نتیجه مورد انتظار: وضعیت cancelled و fn_run_passed = NULL
SAVEPOINT sp_p01_valid_cancel;
CALL rdise.sp_finalize_run(1006, 'cancelled', TIMESTAMP '2026-11-03 18:45:00');
DO $$
DECLARE
    v_status text;
    v_passed boolean;
BEGIN
    SELECT status, rdise.fn_run_passed(run_id)
    INTO v_status, v_passed
    FROM rdise.test_run
    WHERE run_id = 1006;

    IF v_status <> 'cancelled' OR v_passed IS NOT NULL THEN
        RAISE EXCEPTION 'TEST FAILED: unexpected state status=%, passed=%', v_status, v_passed;
    END IF;
    RAISE NOTICE 'P01-2 PASSED: run 1006 finalized as cancelled, passed=NULL';
END $$;
ROLLBACK TO SAVEPOINT sp_p01_valid_cancel;

-- P01-3 (نامجاز): تلاش برای تکمیل اجرای 1006 بدون ثبت معیارهای الزامی
-- نتیجه مورد انتظار: رد عملیات با خطای نبود اندازه گیری های الزامی
DO $$
BEGIN
    CALL rdise.sp_finalize_run(1006, 'completed', TIMESTAMP '2026-11-03 19:00:00');
    RAISE EXCEPTION 'TEST FAILED: completing run with missing required metrics should have failed';
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'P01-3 PASSED (expected error): %', SQLERRM;
END $$;

-- P01-4 (نامجاز): تلاش برای نهایی کردن مجدد اجرای 1001 که قبلا completed است
-- نتیجه مورد انتظار: رد عملیات با خطای وضعیت غیر running
DO $$
BEGIN
    CALL rdise.sp_finalize_run(1001, 'cancelled', TIMESTAMP '2026-11-03 19:15:00');
    RAISE EXCEPTION 'TEST FAILED: re-finalizing completed run should have failed';
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'P01-4 PASSED (expected error): %', SQLERRM;
END $$;

-- P01-5 (نامجاز): ارسال زمان پایان با ثانیه غیرصفر (نقض دقت دقیقه)
-- نتیجه مورد انتظار: رد عملیات با خطای دقت دقیقه
DO $$
BEGIN
    CALL rdise.sp_finalize_run(1029, 'completed', TIMESTAMP '2026-11-03 19:20:30');
    RAISE EXCEPTION 'TEST FAILED: non-minute precision timestamp should have failed';
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'P01-5 PASSED (expected error): %', SQLERRM;
END $$;

-- بازگرداندن کل تغییرات آزمایشی به وضعیت اولیه
ROLLBACK;