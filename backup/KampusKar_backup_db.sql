--
-- PostgreSQL database dump
--

\restrict cNQwADAUKV14n7w81luAwkyZdZs5eboWPaE0bq1ecAG0DTKixw09rl5EjhlfmKn

-- Dumped from database version 18.6
-- Dumped by pg_dump version 18.6

-- Started on 2026-12-08 02:38:41

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- TOC entry 305 (class 1255 OID 34385)
-- Name: fn_campus_kpis(character varying, date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_campus_kpis(p_campus_code character varying, p_from date, p_to date) RETURNS TABLE(requests bigint, completed bigint, completion_pct numeric, avg_wait_minutes numeric, shared_pct numeric, avg_rating numeric, complaints bigint, fares_sle numeric)
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN QUERY
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE r.status = 'Completed'),
           ROUND(100.0 * COUNT(*) FILTER (WHERE r.status = 'Completed') / NULLIF(COUNT(*), 0), 1),
           ROUND(AVG(EXTRACT(EPOCH FROM (r.accepted_at - r.requested_at)) / 60)
                 FILTER (WHERE r.ride_type = 'Private' AND r.accepted_at IS NOT NULL), 1),
           ROUND(100.0 * COUNT(*) FILTER (WHERE r.ride_type = 'Shared') / NULLIF(COUNT(*), 0), 1),
           (SELECT ROUND(AVG(rt.stars), 2) FROM ratings rt JOIN rides r2 ON rt.ride_id = r2.ride_id
             JOIN campuses c2 ON r2.campus_id = c2.campus_id
             WHERE c2.campus_code = p_campus_code AND r2.requested_at::DATE BETWEEN p_from AND p_to),
           (SELECT COUNT(*) FROM complaints cp JOIN rides r3 ON cp.ride_id = r3.ride_id
             JOIN campuses c3 ON r3.campus_id = c3.campus_id
             WHERE c3.campus_code = p_campus_code AND cp.created_at::DATE BETWEEN p_from AND p_to),
           COALESCE(SUM(r.final_fare) FILTER (WHERE r.status = 'Completed'), 0)
    FROM rides r
    JOIN campuses c ON r.campus_id = c.campus_id
    WHERE c.campus_code = p_campus_code
      AND r.requested_at::DATE BETWEEN p_from AND p_to;
END;
$$;


ALTER FUNCTION public.fn_campus_kpis(p_campus_code character varying, p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 302 (class 1255 OID 34381)
-- Name: fn_departure_slot(timestamp without time zone); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_departure_slot(p_time timestamp without time zone) RETURNS character varying
    LANGUAGE plpgsql IMMUTABLE
    AS $$
BEGIN
    IF p_time IS NULL THEN
        RETURN 'On demand';
    ELSIF p_time::TIME BETWEEN '10:30' AND '13:59' THEN
        RETURN 'Morning';          -- after morning classes (departure 11:30)
    ELSIF p_time::TIME BETWEEN '14:00' AND '16:59' THEN
        RETURN 'Afternoon';        -- after afternoon classes (departure 14:30)
    ELSIF p_time::TIME BETWEEN '17:00' AND '19:59' THEN
        RETURN 'Evening';          -- after evening classes (departure 17:30)
    ELSIF p_time::TIME BETWEEN '20:00' AND '23:59' THEN
        RETURN 'Night';            -- after night classes
    ELSE
        RETURN 'Off-peak';
    END IF;
END;
$$;


ALTER FUNCTION public.fn_departure_slot(p_time timestamp without time zone) OWNER TO postgres;

--
-- TOC entry 304 (class 1255 OID 34384)
-- Name: fn_driver_earnings(integer, date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_driver_earnings(p_driver_id integer, p_from date, p_to date) RETURNS TABLE(rides bigint, gross_fare numeric, driver_amount numeric, commission numeric)
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN QUERY
    SELECT COUNT(*),
           COALESCE(SUM(e.gross_fare), 0),
           COALESCE(SUM(e.driver_amount), 0),
           COALESCE(SUM(e.company_amount) FILTER (WHERE e.model_name = 'Independent'), 0)
    FROM ride_earnings e
    JOIN rides r ON e.ride_id = r.ride_id
    WHERE r.driver_id = p_driver_id
      AND r.completed_at::DATE BETWEEN p_from AND p_to;
END;
$$;


ALTER FUNCTION public.fn_driver_earnings(p_driver_id integer, p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 270 (class 1255 OID 34380)
-- Name: fn_estimate_fare(integer, numeric); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_estimate_fare(p_type_id integer, p_distance_km numeric) RETURNS numeric
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_fare NUMERIC;
BEGIN
    SELECT GREATEST(base_fare + per_km_rate * p_distance_km, minimum_fare)
    INTO v_fare
    FROM vehicle_types
    WHERE type_id = p_type_id;

    IF v_fare IS NULL THEN
        RAISE EXCEPTION 'Vehicle type % does not exist.', p_type_id;
    END IF;
    RETURN ROUND(v_fare, 2);
END;
$$;


ALTER FUNCTION public.fn_estimate_fare(p_type_id integer, p_distance_km numeric) OWNER TO postgres;

--
-- TOC entry 301 (class 1255 OID 35051)
-- Name: fn_find_route(integer, character varying, character varying); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_find_route(p_campus_id integer, p_from character varying, p_to character varying) RETURNS TABLE(route_id integer, point_id integer, distance_km numeric)
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN QUERY
    SELECT ro.route_id, pp.point_id, ro.distance_km
    FROM routes ro
    JOIN zones z          ON ro.zone_id = z.zone_id
    JOIN campuses c       ON c.campus_id = ro.campus_id
    JOIN pickup_points pp ON pp.campus_id = ro.campus_id
    CROSS JOIN LATERAL (VALUES (fn_place_key(p_from), fn_place_key(p_to)),
                               (fn_place_key(p_to), fn_place_key(p_from))) AS ends(campus_end, other_end)
    WHERE ro.campus_id = p_campus_id
      AND ends.other_end = fn_place_key(z.zone_name)
      AND (ends.campus_end IN (fn_place_key(pp.point_name), fn_place_key(c.campus_code || ' ' || pp.point_name))
           OR (pp.point_name = 'Main Gate'
               AND (ends.campus_end = fn_place_key(c.campus_code)
                    OR (LENGTH(ends.campus_end) >= 4 AND fn_place_key(c.campus_name) LIKE '%' || ends.campus_end || '%'))))
    ORDER BY ro.route_id
    LIMIT 1;
END;
$$;


ALTER FUNCTION public.fn_find_route(p_campus_id integer, p_from character varying, p_to character varying) OWNER TO postgres;

--
-- TOC entry 271 (class 1255 OID 35050)
-- Name: fn_place_key(character varying); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_place_key(p_place character varying) RETURNS character varying
    LANGUAGE plpgsql IMMUTABLE
    AS $$
BEGIN
    RETURN LOWER(REGEXP_REPLACE(TRIM(p_place), '\s+', ' ', 'g'));
END;
$$;


ALTER FUNCTION public.fn_place_key(p_place character varying) OWNER TO postgres;

--
-- TOC entry 303 (class 1255 OID 34383)
-- Name: fn_recalculate_shares(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_recalculate_shares(p_ride_id integer) RETURNS void
    LANGUAGE plpgsql
    AS $$
BEGIN
    UPDATE ride_passengers rp
    SET fare_share = ROUND(COALESCE(r.final_fare, r.estimated_fare) * rp.seats / fn_seats_booked(p_ride_id), 2)
    FROM rides r
    WHERE rp.ride_id = p_ride_id
      AND r.ride_id = p_ride_id;
END;
$$;


ALTER FUNCTION public.fn_recalculate_shares(p_ride_id integer) OWNER TO postgres;

--
-- TOC entry 269 (class 1255 OID 34382)
-- Name: fn_seats_booked(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_seats_booked(p_ride_id integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN COALESCE((SELECT SUM(seats) FROM ride_passengers WHERE ride_id = p_ride_id), 0);
END;
$$;


ALTER FUNCTION public.fn_seats_booked(p_ride_id integer) OWNER TO postgres;

--
-- TOC entry 296 (class 1255 OID 34470)
-- Name: sp_decide_driver(integer, integer, character varying); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_decide_driver(IN p_driver_id integer, IN p_admin_id integer, IN p_decision character varying)
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF (SELECT role FROM users WHERE user_id = p_admin_id) <> 'Admin' THEN
        RAISE EXCEPTION 'Only an administrator can approve, reject or suspend drivers.';
    END IF;
    IF p_decision NOT IN ('Approved', 'Rejected', 'Suspended') THEN
        RAISE EXCEPTION 'Decision must be Approved, Rejected or Suspended.';
    END IF;

    UPDATE drivers SET approval_status = p_decision, approved_by = p_admin_id WHERE driver_id = p_driver_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Driver % does not exist.', p_driver_id;
    END IF;
    UPDATE users SET account_status = CASE WHEN p_decision = 'Suspended' THEN 'Suspended' ELSE 'Active' END
    WHERE user_id = p_driver_id;
END;
$$;


ALTER PROCEDURE public.sp_decide_driver(IN p_driver_id integer, IN p_admin_id integer, IN p_decision character varying) OWNER TO postgres;

--
-- TOC entry 297 (class 1255 OID 34471)
-- Name: sp_decide_vehicle(integer, character varying); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_decide_vehicle(IN p_vehicle_id integer, IN p_decision character varying)
    LANGUAGE plpgsql
    AS $$
BEGIN
    UPDATE vehicles SET approval_status = p_decision WHERE vehicle_id = p_vehicle_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vehicle % does not exist.', p_vehicle_id;
    END IF;
    INSERT INTO audit_log (table_name, record_id, action, new_value)
    VALUES ('vehicles', p_vehicle_id, 'VEHICLE APPROVAL', p_decision);
END;
$$;


ALTER PROCEDURE public.sp_decide_vehicle(IN p_vehicle_id integer, IN p_decision character varying) OWNER TO postgres;

--
-- TOC entry 298 (class 1255 OID 34472)
-- Name: sp_generate_weekly_settlements(date); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_generate_weekly_settlements(IN p_week_start date)
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF EXTRACT(ISODOW FROM p_week_start) <> 1 THEN
        RAISE EXCEPTION 'The week must start on a Monday.';
    END IF;

    INSERT INTO commission_settlements (driver_id, week_start, week_end, amount_due)
    SELECT r.driver_id, p_week_start, p_week_start + 6, SUM(e.company_amount)
    FROM ride_earnings e JOIN rides r ON e.ride_id = r.ride_id
    WHERE e.model_name = 'Independent'
      AND r.completed_at::DATE BETWEEN p_week_start AND p_week_start + 6
    GROUP BY r.driver_id
    ON CONFLICT (driver_id, week_start)
    DO UPDATE SET amount_due = EXCLUDED.amount_due
    WHERE commission_settlements.status = 'Pending';
END;
$$;


ALTER PROCEDURE public.sp_generate_weekly_settlements(IN p_week_start date) OWNER TO postgres;

--
-- TOC entry 310 (class 1255 OID 34468)
-- Name: sp_match_driver(integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_match_driver(IN p_ride_id integer, INOUT p_driver_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_ride    rides%ROWTYPE;
    v_campus  INT;
    v_vehicle INT;
BEGIN
    SELECT * INTO v_ride FROM rides WHERE ride_id = p_ride_id;
    IF NOT FOUND OR v_ride.status <> 'Requested' THEN
        RAISE EXCEPTION 'Ride % is not waiting for a driver.', p_ride_id;
    END IF;
    v_campus := v_ride.campus_id;

    SELECT a.driver_id, a.vehicle_id INTO p_driver_id, v_vehicle
    FROM v_available_drivers a
    WHERE a.type_id = v_ride.type_id AND a.campus_id = v_campus
    ORDER BY a.rating_avg DESC, a.rating_count DESC, a.driver_id
    LIMIT 1;

    IF p_driver_id IS NULL THEN
        RAISE EXCEPTION 'No % driver is available at the moment. Please try again shortly.',
            (SELECT type_name FROM vehicle_types WHERE type_id = v_ride.type_id);
    END IF;

    UPDATE rides
    SET driver_id = p_driver_id, vehicle_id = v_vehicle, status = 'Accepted'
    WHERE ride_id = p_ride_id;
END;
$$;


ALTER PROCEDURE public.sp_match_driver(IN p_ride_id integer, INOUT p_driver_id integer) OWNER TO postgres;

--
-- TOC entry 309 (class 1255 OID 35118)
-- Name: sp_request_ride(integer, character varying, character varying, character varying, character varying, character varying, timestamp without time zone, integer, numeric, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_request_ride(IN p_passenger_id integer, IN p_campus_code character varying, IN p_pickup character varying, IN p_dropoff character varying, IN p_vehicle_type character varying, IN p_ride_type character varying, IN p_scheduled_for timestamp without time zone DEFAULT NULL::timestamp without time zone, IN p_seats integer DEFAULT 1, IN p_distance_km numeric DEFAULT NULL::numeric, INOUT p_ride_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_campus_id INT;
    v_type_id   INT;
    v_capacity  SMALLINT;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM passengers p JOIN users u ON p.passenger_id = u.user_id
                   WHERE p.passenger_id = p_passenger_id AND u.account_status = 'Active') THEN
        RAISE EXCEPTION 'Passenger % does not exist or is suspended.', p_passenger_id;
    END IF;

    SELECT campus_id INTO v_campus_id FROM campuses
    WHERE campus_code = UPPER(TRIM(p_campus_code)) AND status IN ('Pilot', 'Active');
    IF v_campus_id IS NULL THEN
        RAISE EXCEPTION 'KampusKar does not serve the campus %.', p_campus_code;
    END IF;
    IF COALESCE(TRIM(p_pickup), '') = '' OR COALESCE(TRIM(p_dropoff), '') = '' THEN
        RAISE EXCEPTION 'Type where you are and where you are going.';
    END IF;

    SELECT type_id, max_passengers INTO v_type_id, v_capacity FROM vehicle_types WHERE type_name = p_vehicle_type;
    IF v_type_id IS NULL THEN
        RAISE EXCEPTION 'Unknown vehicle type %.', p_vehicle_type;
    END IF;

    p_ride_id := NULL;
    IF p_ride_type = 'Shared' THEN
        SELECT r.ride_id INTO p_ride_id
        FROM rides r
        WHERE r.ride_type = 'Shared' AND r.campus_id = v_campus_id AND r.type_id = v_type_id
          AND fn_place_key(r.pickup_location)  = fn_place_key(p_pickup)
          AND fn_place_key(r.dropoff_location) = fn_place_key(p_dropoff)
          AND r.status IN ('Requested', 'Accepted')
          AND r.scheduled_for BETWEEN p_scheduled_for - INTERVAL '15 minutes' AND p_scheduled_for + INTERVAL '15 minutes'
          AND fn_seats_booked(r.ride_id) + p_seats <= v_capacity
          AND NOT EXISTS (SELECT 1 FROM ride_passengers x WHERE x.ride_id = r.ride_id AND x.passenger_id = p_passenger_id)
        ORDER BY ABS(EXTRACT(EPOCH FROM (r.scheduled_for - p_scheduled_for)))
        LIMIT 1;
    END IF;

    IF p_ride_id IS NULL THEN
        INSERT INTO rides (ride_type, campus_id, pickup_location, dropoff_location, type_id, scheduled_for, distance_km)
        VALUES (p_ride_type, v_campus_id, TRIM(p_pickup), TRIM(p_dropoff), v_type_id, p_scheduled_for, p_distance_km)
        RETURNING ride_id INTO p_ride_id;
    END IF;

    INSERT INTO ride_passengers (ride_id, passenger_id, seats) VALUES (p_ride_id, p_passenger_id, p_seats);
END;
$$;


ALTER PROCEDURE public.sp_request_ride(IN p_passenger_id integer, IN p_campus_code character varying, IN p_pickup character varying, IN p_dropoff character varying, IN p_vehicle_type character varying, IN p_ride_type character varying, IN p_scheduled_for timestamp without time zone, IN p_seats integer, IN p_distance_km numeric, INOUT p_ride_id integer) OWNER TO postgres;

--
-- TOC entry 300 (class 1255 OID 34474)
-- Name: sp_resolve_complaint(integer, integer, character varying, character varying, boolean); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_resolve_complaint(IN p_complaint_id integer, IN p_handler_id integer, IN p_status character varying, IN p_resolution character varying, IN p_suspend_driver boolean DEFAULT false)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_driver INT;
    v_admin  INT;
BEGIN
    IF p_status NOT IN ('Resolved', 'Dismissed') THEN
        RAISE EXCEPTION 'A complaint is closed as Resolved or Dismissed.';
    END IF;

    UPDATE complaints
    SET status = p_status, resolution = p_resolution, handled_by = p_handler_id, resolved_at = NOW()
    WHERE complaint_id = p_complaint_id
    RETURNING (SELECT driver_id FROM rides WHERE ride_id = complaints.ride_id) INTO v_driver;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Complaint % does not exist.', p_complaint_id;
    END IF;

    IF p_suspend_driver AND v_driver IS NOT NULL THEN
        SELECT user_id INTO v_admin FROM users WHERE role = 'Admin' ORDER BY user_id LIMIT 1;
        CALL sp_decide_driver(v_driver, v_admin, 'Suspended');
    END IF;
END;
$$;


ALTER PROCEDURE public.sp_resolve_complaint(IN p_complaint_id integer, IN p_handler_id integer, IN p_status character varying, IN p_resolution character varying, IN p_suspend_driver boolean) OWNER TO postgres;

--
-- TOC entry 299 (class 1255 OID 34473)
-- Name: sp_settle_commission(integer, numeric, character varying, character varying); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_settle_commission(IN p_settlement_id integer, IN p_amount numeric, IN p_method character varying, IN p_reference character varying)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_due NUMERIC;
BEGIN
    SELECT amount_due INTO v_due FROM commission_settlements WHERE settlement_id = p_settlement_id AND status = 'Pending';
    IF v_due IS NULL THEN
        RAISE EXCEPTION 'Settlement % does not exist or is already settled.', p_settlement_id;
    END IF;
    IF p_amount < v_due THEN
        RAISE EXCEPTION 'SLE % is less than the SLE % owed for this week.', p_amount, v_due;
    END IF;

    UPDATE commission_settlements
    SET amount_paid = p_amount, method = p_method, reference = p_reference, status = 'Settled', settled_at = NOW()
    WHERE settlement_id = p_settlement_id;
END;
$$;


ALTER PROCEDURE public.sp_settle_commission(IN p_settlement_id integer, IN p_amount numeric, IN p_method character varying, IN p_reference character varying) OWNER TO postgres;

--
-- TOC entry 295 (class 1255 OID 34469)
-- Name: sp_update_ride_status(integer, character varying, character varying); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_update_ride_status(IN p_ride_id integer, IN p_status character varying, IN p_reason character varying DEFAULT NULL::character varying)
    LANGUAGE plpgsql
    AS $$
BEGIN
    UPDATE rides
    SET status = p_status,
        cancel_reason = CASE WHEN p_status = 'Cancelled' THEN COALESCE(p_reason, 'Cancelled') ELSE cancel_reason END
    WHERE ride_id = p_ride_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ride % does not exist.', p_ride_id;
    END IF;
END;
$$;


ALTER PROCEDURE public.sp_update_ride_status(IN p_ride_id integer, IN p_status character varying, IN p_reason character varying) OWNER TO postgres;

--
-- TOC entry 290 (class 1255 OID 34406)
-- Name: trg_fn_complaint_safety(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_complaint_safety() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_driver INT;
BEGIN
    IF NEW.category <> 'Safety' THEN
        RETURN NEW;
    END IF;
    NEW.status := 'Investigating';
    SELECT driver_id INTO v_driver FROM rides WHERE ride_id = NEW.ride_id;
    IF v_driver IS NOT NULL THEN
        UPDATE drivers SET is_online = FALSE WHERE driver_id = v_driver;
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value)
        VALUES ('drivers', v_driver, 'TAKEN OFFLINE', 'Safety complaint received', 'Waiting for investigation');
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_complaint_safety() OWNER TO postgres;

--
-- TOC entry 291 (class 1255 OID 34408)
-- Name: trg_fn_driver_approval(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_driver_approval() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF OLD.approval_status = NEW.approval_status THEN
        RETURN NEW;
    END IF;
    IF NEW.approval_status = 'Approved' THEN
        NEW.approved_at := NOW();
    ELSE
        NEW.is_online := FALSE;
    END IF;

    INSERT INTO audit_log (table_name, record_id, action, old_value, new_value)
    VALUES ('drivers', NEW.driver_id, 'DRIVER APPROVAL', OLD.approval_status, NEW.approval_status);
    INSERT INTO sms_outbox (user_id, message)
    VALUES (NEW.driver_id, 'KampusKar: your driver account is now ' || UPPER(NEW.approval_status) || '.');
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_driver_approval() OWNER TO postgres;

--
-- TOC entry 292 (class 1255 OID 34410)
-- Name: trg_fn_driver_online(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_driver_online() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.is_online AND NEW.approval_status <> 'Approved' THEN
        RAISE EXCEPTION 'Only an approved driver can go online.';
    END IF;
    IF NEW.is_online AND NEW.licence_expiry < CURRENT_DATE THEN
        RAISE EXCEPTION 'The driving licence has expired.';
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_driver_online() OWNER TO postgres;

--
-- TOC entry 294 (class 1255 OID 34414)
-- Name: trg_fn_payment_check(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_payment_check() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_status VARCHAR(12);
    v_share  NUMERIC;
BEGIN
    SELECT r.status, rp.fare_share INTO v_status, v_share
    FROM rides r JOIN ride_passengers rp ON r.ride_id = rp.ride_id
    WHERE r.ride_id = NEW.ride_id AND rp.passenger_id = NEW.passenger_id;

    IF v_status <> 'Completed' THEN
        RAISE EXCEPTION 'A payment can only be recorded for a completed ride.';
    END IF;
    IF NEW.amount <> v_share THEN
        RAISE EXCEPTION 'The amount (SLE %) does not match the passenger''s fare share (SLE %).', NEW.amount, v_share;
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_payment_check() OWNER TO postgres;

--
-- TOC entry 289 (class 1255 OID 34404)
-- Name: trg_fn_rating_average(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_rating_average() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_driver INT;
BEGIN
    SELECT driver_id INTO v_driver FROM rides WHERE ride_id = COALESCE(NEW.ride_id, OLD.ride_id);
    UPDATE drivers d
    SET rating_avg   = COALESCE((SELECT ROUND(AVG(rt.stars), 2) FROM ratings rt JOIN rides r ON rt.ride_id = r.ride_id
                                 WHERE r.driver_id = v_driver), 0),
        rating_count = (SELECT COUNT(*) FROM ratings rt JOIN rides r ON rt.ride_id = r.ride_id WHERE r.driver_id = v_driver)
    WHERE d.driver_id = v_driver;
    RETURN NULL;
END;
$$;


ALTER FUNCTION public.trg_fn_rating_average() OWNER TO postgres;

--
-- TOC entry 288 (class 1255 OID 34402)
-- Name: trg_fn_rating_check(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_rating_check() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF (SELECT status FROM rides WHERE ride_id = NEW.ride_id) <> 'Completed' THEN
        RAISE EXCEPTION 'Only a completed ride can be rated.';
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_rating_check() OWNER TO postgres;

--
-- TOC entry 285 (class 1255 OID 34396)
-- Name: trg_fn_ride_audit(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_ride_audit() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    INSERT INTO audit_log (table_name, record_id, action, old_value, new_value)
    VALUES ('rides', NEW.ride_id, 'RIDE STATUS', NEW.ride_code || ': ' || OLD.status, NEW.ride_code || ': ' || NEW.status);
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_ride_audit() OWNER TO postgres;

--
-- TOC entry 286 (class 1255 OID 34398)
-- Name: trg_fn_ride_capacity(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_ride_capacity() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_ride     rides%ROWTYPE;
    v_capacity SMALLINT;
    v_booked   INT;
BEGIN
    SELECT * INTO v_ride FROM rides WHERE ride_id = NEW.ride_id;
    SELECT max_passengers INTO v_capacity FROM vehicle_types WHERE type_id = v_ride.type_id;

    IF v_ride.status NOT IN ('Requested', 'Accepted') THEN
        RAISE EXCEPTION 'Ride % is % and cannot take new passengers.', v_ride.ride_code, v_ride.status;
    END IF;

    SELECT COALESCE(SUM(seats), 0), COUNT(*) INTO v_booked
    FROM ride_passengers
    WHERE ride_id = NEW.ride_id AND passenger_id <> NEW.passenger_id;

    IF v_ride.ride_type = 'Private' AND v_booked > 0 THEN
        RAISE EXCEPTION 'Ride % is a private ride and already has a passenger.', v_ride.ride_code;
    END IF;
    IF v_booked + NEW.seats > v_capacity THEN
        RAISE EXCEPTION 'Ride % has only % seat(s) left (limit %).', v_ride.ride_code, v_capacity - v_booked, v_capacity;
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_ride_capacity() OWNER TO postgres;

--
-- TOC entry 306 (class 1255 OID 34390)
-- Name: trg_fn_ride_driver_check(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_ride_driver_check() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_driver_status  VARCHAR(10);
    v_account_status VARCHAR(10);
    v_vehicle        RECORD;
BEGIN
    IF NEW.driver_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT d.approval_status, u.account_status INTO v_driver_status, v_account_status
    FROM drivers d JOIN users u ON d.driver_id = u.user_id
    WHERE d.driver_id = NEW.driver_id;
    IF v_driver_status <> 'Approved' OR v_account_status <> 'Active' THEN
        RAISE EXCEPTION 'Driver % is not approved to receive bookings (status: %).', NEW.driver_id, v_driver_status;
    END IF;

    SELECT v.* INTO v_vehicle
    FROM vehicles v
    JOIN driver_assignments da ON da.vehicle_id = v.vehicle_id
    WHERE da.driver_id = NEW.driver_id AND da.end_date IS NULL AND v.vehicle_id = NEW.vehicle_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vehicle % is not currently assigned to driver %.', NEW.vehicle_id, NEW.driver_id;
    END IF;
    IF v_vehicle.approval_status <> 'Approved'
       OR v_vehicle.insurance_expiry < CURRENT_DATE OR v_vehicle.roadworthy_expiry < CURRENT_DATE THEN
        RAISE EXCEPTION 'Vehicle % is not approved, insured and roadworthy.', v_vehicle.registration_no;
    END IF;
    IF v_vehicle.type_id <> NEW.type_id THEN
        RAISE EXCEPTION 'Vehicle % is not the type of vehicle the passenger requested.', v_vehicle.registration_no;
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_ride_driver_check() OWNER TO postgres;

--
-- TOC entry 307 (class 1255 OID 34392)
-- Name: trg_fn_ride_earnings(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_ride_earnings() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_model  revenue_models%ROWTYPE;
    v_driver NUMERIC;
    v_owner  NUMERIC;
BEGIN
    SELECT m.* INTO v_model
    FROM vehicles v JOIN revenue_models m ON v.supply_model = m.model_name
    WHERE v.vehicle_id = NEW.vehicle_id;

    v_driver := ROUND(NEW.final_fare * v_model.driver_pct / 100, 2);
    v_owner  := ROUND(NEW.final_fare * v_model.owner_pct  / 100, 2);

    INSERT INTO ride_earnings (ride_id, model_name, gross_fare, driver_amount, owner_amount, company_amount)
    VALUES (NEW.ride_id, v_model.model_name, NEW.final_fare, v_driver, v_owner, NEW.final_fare - v_driver - v_owner);

    PERFORM fn_recalculate_shares(NEW.ride_id);
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_ride_earnings() OWNER TO postgres;

--
-- TOC entry 283 (class 1255 OID 34386)
-- Name: trg_fn_ride_prepare(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_ride_prepare() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_found        RECORD;
    v_point_campus INT;
    v_route_campus INT;
    v_distance     NUMERIC;
BEGIN
    IF NEW.campus_id IS NULL AND NEW.pickup_point_id IS NOT NULL THEN
        SELECT campus_id INTO NEW.campus_id FROM pickup_points WHERE point_id = NEW.pickup_point_id;
    END IF;
    IF fn_place_key(NEW.pickup_location) = fn_place_key(NEW.dropoff_location) THEN
        RAISE EXCEPTION 'The pickup and drop-off places are the same.';
    END IF;

    IF NEW.route_id IS NULL THEN
        SELECT * INTO v_found FROM fn_find_route(NEW.campus_id, NEW.pickup_location, NEW.dropoff_location);
        IF FOUND THEN
            NEW.route_id        := v_found.route_id;
            NEW.pickup_point_id := COALESCE(NEW.pickup_point_id, v_found.point_id);
        END IF;
    END IF;

    SELECT campus_id INTO v_point_campus FROM pickup_points WHERE point_id = NEW.pickup_point_id;
    SELECT campus_id, distance_km INTO v_route_campus, v_distance FROM routes WHERE route_id = NEW.route_id;
    IF NEW.pickup_point_id IS NOT NULL AND v_point_campus <> NEW.campus_id
       OR NEW.route_id IS NOT NULL AND v_route_campus <> NEW.campus_id THEN
        RAISE EXCEPTION 'The pickup point or route belongs to a different campus.';
    END IF;

    NEW.distance_km := COALESCE(NEW.distance_km, v_distance);
    IF NEW.distance_km IS NULL THEN
        RAISE EXCEPTION 'KampusKar does not know the distance from % to %. Please enter the approximate distance in km.',
            NEW.pickup_location, NEW.dropoff_location;
    END IF;
    IF NEW.ride_type = 'Shared' AND NEW.scheduled_for IS NULL THEN
        RAISE EXCEPTION 'A shared ride needs a departure time.';
    END IF;

    NEW.estimated_fare := fn_estimate_fare(NEW.type_id, NEW.distance_km);
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_ride_prepare() OWNER TO postgres;

--
-- TOC entry 287 (class 1255 OID 34400)
-- Name: trg_fn_ride_shares(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_ride_shares() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    PERFORM fn_recalculate_shares(COALESCE(NEW.ride_id, OLD.ride_id));
    RETURN NULL;
END;
$$;


ALTER FUNCTION public.trg_fn_ride_shares() OWNER TO postgres;

--
-- TOC entry 308 (class 1255 OID 34394)
-- Name: trg_fn_ride_sms(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_ride_sms() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_text VARCHAR(320);
BEGIN
    IF NEW.status = 'Accepted' THEN
        SELECT 'KampusKar ' || NEW.ride_code || ': ' || u.full_name || ' (' || u.phone || ', rating '
               || d.rating_avg || ') is coming in ' || vt.type_name || ' ' || v.registration_no
               || ' to pick you up at ' || NEW.pickup_location
               || COALESCE(' at ' || TO_CHAR(NEW.scheduled_for, 'HH24:MI'), '') || '.'
        INTO v_text
        FROM users u JOIN drivers d ON d.driver_id = u.user_id, vehicles v
        JOIN vehicle_types vt ON v.type_id = vt.type_id
        WHERE u.user_id = NEW.driver_id AND v.vehicle_id = NEW.vehicle_id;
    ELSIF NEW.status = 'Cancelled' THEN
        v_text := 'KampusKar ' || NEW.ride_code || ' was cancelled: ' || NEW.cancel_reason || '.';
    ELSE
        RETURN NEW;
    END IF;

    INSERT INTO sms_outbox (user_id, ride_id, message)
    SELECT rp.passenger_id, NEW.ride_id,
           v_text || ' Your fare: SLE ' || rp.fare_share || '.'
    FROM ride_passengers rp
    WHERE rp.ride_id = NEW.ride_id;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_ride_sms() OWNER TO postgres;

--
-- TOC entry 284 (class 1255 OID 34388)
-- Name: trg_fn_ride_status_flow(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_ride_status_flow() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF OLD.status = NEW.status THEN
        RETURN NEW;
    END IF;

    IF NOT ((OLD.status = 'Requested'   AND NEW.status IN ('Accepted', 'Cancelled')) OR
            (OLD.status = 'Accepted'    AND NEW.status IN ('In Progress', 'Cancelled')) OR
            (OLD.status = 'In Progress' AND NEW.status = 'Completed')) THEN
        RAISE EXCEPTION 'Ride % cannot change from % to %.', OLD.ride_code, OLD.status, NEW.status;
    END IF;

    IF NEW.status = 'Accepted' THEN
        NEW.accepted_at := NOW();
    ELSIF NEW.status = 'In Progress' THEN
        IF fn_seats_booked(NEW.ride_id) = 0 THEN
            RAISE EXCEPTION 'Ride % has no passengers.', NEW.ride_code;
        END IF;
        NEW.started_at := NOW();
    ELSIF NEW.status = 'Completed' THEN
        NEW.completed_at := NOW();
        NEW.final_fare   := COALESCE(NEW.final_fare, NEW.estimated_fare);
    ELSIF NEW.status = 'Cancelled' THEN
        NEW.cancelled_at  := NOW();
        NEW.cancel_reason := COALESCE(NEW.cancel_reason, 'Cancelled');
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_ride_status_flow() OWNER TO postgres;

--
-- TOC entry 293 (class 1255 OID 34412)
-- Name: trg_fn_vehicle_documents(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_vehicle_documents() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.approval_status = 'Approved'
       AND (NEW.roadworthy_expiry < CURRENT_DATE OR NEW.insurance_expiry < CURRENT_DATE) THEN
        RAISE EXCEPTION 'Vehicle % cannot be approved: roadworthiness or insurance has expired.', NEW.registration_no;
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_vehicle_documents() OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- TOC entry 258 (class 1259 OID 35015)
-- Name: audit_log; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.audit_log (
    log_id integer NOT NULL,
    table_name character varying(30) NOT NULL,
    record_id integer NOT NULL,
    action character varying(40) NOT NULL,
    old_value character varying(120),
    new_value character varying(120),
    changed_by character varying(60) DEFAULT CURRENT_USER NOT NULL,
    changed_at timestamp without time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.audit_log OWNER TO postgres;

--
-- TOC entry 257 (class 1259 OID 35014)
-- Name: audit_log_log_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.audit_log_log_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.audit_log_log_id_seq OWNER TO postgres;

--
-- TOC entry 5433 (class 0 OID 0)
-- Dependencies: 257
-- Name: audit_log_log_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.audit_log_log_id_seq OWNED BY public.audit_log.log_id;


--
-- TOC entry 220 (class 1259 OID 34478)
-- Name: campuses; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.campuses (
    campus_id integer NOT NULL,
    campus_code character varying(8) NOT NULL,
    campus_name character varying(80) NOT NULL,
    city character varying(30) NOT NULL,
    status character varying(10) DEFAULT 'Planned'::character varying NOT NULL,
    launch_phase smallint NOT NULL,
    CONSTRAINT campuses_campus_code_check CHECK (((campus_code)::text ~ '^[A-Z]{2,8}$'::text)),
    CONSTRAINT campuses_launch_phase_check CHECK (((launch_phase >= 1) AND (launch_phase <= 4))),
    CONSTRAINT campuses_status_check CHECK (((status)::text = ANY ((ARRAY['Pilot'::character varying, 'Active'::character varying, 'Planned'::character varying])::text[])))
);


ALTER TABLE public.campuses OWNER TO postgres;

--
-- TOC entry 219 (class 1259 OID 34477)
-- Name: campuses_campus_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.campuses_campus_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.campuses_campus_id_seq OWNER TO postgres;

--
-- TOC entry 5434 (class 0 OID 0)
-- Dependencies: 219
-- Name: campuses_campus_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.campuses_campus_id_seq OWNED BY public.campuses.campus_id;


--
-- TOC entry 248 (class 1259 OID 34884)
-- Name: commission_settlements; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.commission_settlements (
    settlement_id integer NOT NULL,
    driver_id integer NOT NULL,
    week_start date NOT NULL,
    week_end date NOT NULL,
    amount_due numeric(10,2) NOT NULL,
    amount_paid numeric(10,2) DEFAULT 0 NOT NULL,
    method character varying(15),
    reference character varying(30),
    status character varying(10) DEFAULT 'Pending'::character varying NOT NULL,
    settled_at timestamp without time zone,
    CONSTRAINT commission_settlements_amount_due_check CHECK ((amount_due >= (0)::numeric)),
    CONSTRAINT commission_settlements_amount_paid_check CHECK ((amount_paid >= (0)::numeric)),
    CONSTRAINT commission_settlements_check CHECK ((week_end = (week_start + 6))),
    CONSTRAINT commission_settlements_check1 CHECK ((((status)::text <> 'Settled'::text) OR ((amount_paid >= amount_due) AND (settled_at IS NOT NULL)))),
    CONSTRAINT commission_settlements_method_check CHECK (((method)::text = ANY ((ARRAY['Cash'::character varying, 'Orange Money'::character varying, 'Afrimoney'::character varying])::text[]))),
    CONSTRAINT commission_settlements_status_check CHECK (((status)::text = ANY ((ARRAY['Pending'::character varying, 'Settled'::character varying])::text[]))),
    CONSTRAINT commission_settlements_week_start_check CHECK ((EXTRACT(isodow FROM week_start) = (1)::numeric))
);


ALTER TABLE public.commission_settlements OWNER TO postgres;

--
-- TOC entry 247 (class 1259 OID 34883)
-- Name: commission_settlements_settlement_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.commission_settlements_settlement_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.commission_settlements_settlement_id_seq OWNER TO postgres;

--
-- TOC entry 5435 (class 0 OID 0)
-- Dependencies: 247
-- Name: commission_settlements_settlement_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.commission_settlements_settlement_id_seq OWNED BY public.commission_settlements.settlement_id;


--
-- TOC entry 254 (class 1259 OID 34955)
-- Name: complaints; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.complaints (
    complaint_id integer NOT NULL,
    ride_id integer,
    passenger_id integer NOT NULL,
    category character varying(20) NOT NULL,
    description character varying(300) NOT NULL,
    status character varying(15) DEFAULT 'Open'::character varying NOT NULL,
    resolution character varying(300),
    handled_by integer,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    resolved_at timestamp without time zone,
    CONSTRAINT complaints_category_check CHECK (((category)::text = ANY ((ARRAY['Fare'::character varying, 'Safety'::character varying, 'Driver Conduct'::character varying, 'Lost Item'::character varying, 'Vehicle Condition'::character varying, 'App Problem'::character varying, 'Other'::character varying])::text[]))),
    CONSTRAINT complaints_check CHECK ((((status)::text <> ALL ((ARRAY['Resolved'::character varying, 'Dismissed'::character varying])::text[])) OR ((resolution IS NOT NULL) AND (resolved_at IS NOT NULL)))),
    CONSTRAINT complaints_status_check CHECK (((status)::text = ANY ((ARRAY['Open'::character varying, 'Investigating'::character varying, 'Resolved'::character varying, 'Dismissed'::character varying])::text[])))
);


ALTER TABLE public.complaints OWNER TO postgres;

--
-- TOC entry 253 (class 1259 OID 34954)
-- Name: complaints_complaint_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.complaints_complaint_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.complaints_complaint_id_seq OWNER TO postgres;

--
-- TOC entry 5436 (class 0 OID 0)
-- Dependencies: 253
-- Name: complaints_complaint_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.complaints_complaint_id_seq OWNED BY public.complaints.complaint_id;


--
-- TOC entry 239 (class 1259 OID 34720)
-- Name: driver_assignments; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.driver_assignments (
    assignment_id integer NOT NULL,
    driver_id integer NOT NULL,
    vehicle_id integer NOT NULL,
    start_date date NOT NULL,
    end_date date,
    CONSTRAINT driver_assignments_check CHECK (((end_date IS NULL) OR (end_date >= start_date)))
);


ALTER TABLE public.driver_assignments OWNER TO postgres;

--
-- TOC entry 238 (class 1259 OID 34719)
-- Name: driver_assignments_assignment_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.driver_assignments_assignment_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.driver_assignments_assignment_id_seq OWNER TO postgres;

--
-- TOC entry 5437 (class 0 OID 0)
-- Dependencies: 238
-- Name: driver_assignments_assignment_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.driver_assignments_assignment_id_seq OWNED BY public.driver_assignments.assignment_id;


--
-- TOC entry 233 (class 1259 OID 34632)
-- Name: drivers; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.drivers (
    driver_id integer NOT NULL,
    licence_no character varying(20) NOT NULL,
    licence_expiry date NOT NULL,
    employment_type character varying(12) NOT NULL,
    approval_status character varying(10) DEFAULT 'Pending'::character varying NOT NULL,
    approved_by integer,
    approved_at timestamp without time zone,
    is_online boolean DEFAULT false NOT NULL,
    rating_avg numeric(3,2) DEFAULT 0 NOT NULL,
    rating_count integer DEFAULT 0 NOT NULL,
    CONSTRAINT drivers_approval_status_check CHECK (((approval_status)::text = ANY ((ARRAY['Pending'::character varying, 'Approved'::character varying, 'Rejected'::character varying, 'Suspended'::character varying])::text[]))),
    CONSTRAINT drivers_check CHECK ((((approval_status)::text <> 'Approved'::text) OR (approved_at IS NOT NULL))),
    CONSTRAINT drivers_employment_type_check CHECK (((employment_type)::text = ANY ((ARRAY['Independent'::character varying, 'Employed'::character varying])::text[]))),
    CONSTRAINT drivers_rating_avg_check CHECK (((rating_avg >= (0)::numeric) AND (rating_avg <= (5)::numeric))),
    CONSTRAINT drivers_rating_count_check CHECK ((rating_count >= 0))
);


ALTER TABLE public.drivers OWNER TO postgres;

--
-- TOC entry 232 (class 1259 OID 34617)
-- Name: passengers; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.passengers (
    passenger_id integer NOT NULL,
    university_id character varying(20),
    category character varying(10) NOT NULL,
    CONSTRAINT passengers_category_check CHECK (((category)::text = ANY ((ARRAY['Student'::character varying, 'Lecturer'::character varying, 'Staff'::character varying])::text[])))
);


ALTER TABLE public.passengers OWNER TO postgres;

--
-- TOC entry 245 (class 1259 OID 34833)
-- Name: payments; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.payments (
    payment_id integer NOT NULL,
    ride_id integer NOT NULL,
    passenger_id integer NOT NULL,
    amount numeric(8,2) NOT NULL,
    method character varying(15) NOT NULL,
    paid_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT payments_amount_check CHECK ((amount > (0)::numeric)),
    CONSTRAINT payments_method_check CHECK (((method)::text = ANY ((ARRAY['Cash'::character varying, 'Orange Money'::character varying, 'Afrimoney'::character varying])::text[])))
);


ALTER TABLE public.payments OWNER TO postgres;

--
-- TOC entry 244 (class 1259 OID 34832)
-- Name: payments_payment_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.payments_payment_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.payments_payment_id_seq OWNER TO postgres;

--
-- TOC entry 5438 (class 0 OID 0)
-- Dependencies: 244
-- Name: payments_payment_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.payments_payment_id_seq OWNED BY public.payments.payment_id;


--
-- TOC entry 222 (class 1259 OID 34499)
-- Name: pickup_points; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.pickup_points (
    point_id integer NOT NULL,
    campus_id integer NOT NULL,
    point_name character varying(60) NOT NULL,
    description character varying(150),
    is_standby boolean DEFAULT false NOT NULL
);


ALTER TABLE public.pickup_points OWNER TO postgres;

--
-- TOC entry 221 (class 1259 OID 34498)
-- Name: pickup_points_point_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.pickup_points_point_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.pickup_points_point_id_seq OWNER TO postgres;

--
-- TOC entry 5439 (class 0 OID 0)
-- Dependencies: 221
-- Name: pickup_points_point_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.pickup_points_point_id_seq OWNED BY public.pickup_points.point_id;


--
-- TOC entry 260 (class 1259 OID 35030)
-- Name: places; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.places (
    place_id integer NOT NULL,
    place_key character varying(160) NOT NULL,
    display_name character varying(300) NOT NULL,
    latitude numeric(9,6) NOT NULL,
    longitude numeric(9,6) NOT NULL,
    source character varying(20) DEFAULT 'OpenStreetMap'::character varying NOT NULL,
    looked_up_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT places_latitude_check CHECK (((latitude >= 6.8) AND (latitude <= 10.1))),
    CONSTRAINT places_longitude_check CHECK (((longitude >= '-13.4'::numeric) AND (longitude <= '-10.2'::numeric))),
    CONSTRAINT places_source_check CHECK (((source)::text = ANY ((ARRAY['OpenStreetMap'::character varying, 'Manual'::character varying])::text[])))
);


ALTER TABLE public.places OWNER TO postgres;

--
-- TOC entry 259 (class 1259 OID 35029)
-- Name: places_place_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.places_place_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.places_place_id_seq OWNER TO postgres;

--
-- TOC entry 5440 (class 0 OID 0)
-- Dependencies: 259
-- Name: places_place_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.places_place_id_seq OWNED BY public.places.place_id;


--
-- TOC entry 252 (class 1259 OID 34934)
-- Name: ratings; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.ratings (
    rating_id integer NOT NULL,
    ride_id integer NOT NULL,
    passenger_id integer NOT NULL,
    stars smallint NOT NULL,
    comment character varying(200),
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT ratings_stars_check CHECK (((stars >= 1) AND (stars <= 5)))
);


ALTER TABLE public.ratings OWNER TO postgres;

--
-- TOC entry 251 (class 1259 OID 34933)
-- Name: ratings_rating_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.ratings_rating_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.ratings_rating_id_seq OWNER TO postgres;

--
-- TOC entry 5441 (class 0 OID 0)
-- Dependencies: 251
-- Name: ratings_rating_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.ratings_rating_id_seq OWNED BY public.ratings.rating_id;


--
-- TOC entry 229 (class 1259 OID 34573)
-- Name: revenue_models; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.revenue_models (
    model_name character varying(15) NOT NULL,
    description character varying(120) NOT NULL,
    driver_pct numeric(5,2) NOT NULL,
    owner_pct numeric(5,2) NOT NULL,
    company_pct numeric(5,2) NOT NULL,
    CONSTRAINT revenue_models_check CHECK ((((driver_pct + owner_pct) + company_pct) = (100)::numeric)),
    CONSTRAINT revenue_models_company_pct_check CHECK (((company_pct >= (0)::numeric) AND (company_pct <= (100)::numeric))),
    CONSTRAINT revenue_models_driver_pct_check CHECK (((driver_pct >= (0)::numeric) AND (driver_pct <= (100)::numeric))),
    CONSTRAINT revenue_models_model_name_check CHECK (((model_name)::text = ANY ((ARRAY['Independent'::character varying, 'Partnership'::character varying, 'Company'::character varying])::text[]))),
    CONSTRAINT revenue_models_owner_pct_check CHECK (((owner_pct >= (0)::numeric) AND (owner_pct <= (100)::numeric)))
);


ALTER TABLE public.revenue_models OWNER TO postgres;

--
-- TOC entry 240 (class 1259 OID 34741)
-- Name: ride_code_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.ride_code_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.ride_code_seq OWNER TO postgres;

--
-- TOC entry 246 (class 1259 OID 34855)
-- Name: ride_earnings; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.ride_earnings (
    ride_id integer NOT NULL,
    model_name character varying(15) NOT NULL,
    gross_fare numeric(8,2) NOT NULL,
    driver_amount numeric(8,2) NOT NULL,
    owner_amount numeric(8,2) NOT NULL,
    company_amount numeric(8,2) NOT NULL,
    recorded_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT ride_earnings_check CHECK ((((driver_amount + owner_amount) + company_amount) = gross_fare)),
    CONSTRAINT ride_earnings_company_amount_check CHECK ((company_amount >= (0)::numeric)),
    CONSTRAINT ride_earnings_driver_amount_check CHECK ((driver_amount >= (0)::numeric)),
    CONSTRAINT ride_earnings_gross_fare_check CHECK ((gross_fare >= (0)::numeric)),
    CONSTRAINT ride_earnings_owner_amount_check CHECK ((owner_amount >= (0)::numeric))
);


ALTER TABLE public.ride_earnings OWNER TO postgres;

--
-- TOC entry 243 (class 1259 OID 34807)
-- Name: ride_passengers; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.ride_passengers (
    ride_id integer NOT NULL,
    passenger_id integer NOT NULL,
    seats smallint DEFAULT 1 NOT NULL,
    fare_share numeric(8,2) DEFAULT 0 NOT NULL,
    booked_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT ride_passengers_fare_share_check CHECK ((fare_share >= (0)::numeric)),
    CONSTRAINT ride_passengers_seats_check CHECK (((seats >= 1) AND (seats <= 4)))
);


ALTER TABLE public.ride_passengers OWNER TO postgres;

--
-- TOC entry 242 (class 1259 OID 34743)
-- Name: rides; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.rides (
    ride_id integer NOT NULL,
    ride_code character varying(8) DEFAULT ('KK-'::text || lpad((nextval('public.ride_code_seq'::regclass))::text, 5, '0'::text)) NOT NULL,
    ride_type character varying(8) NOT NULL,
    campus_id integer NOT NULL,
    pickup_location character varying(120) NOT NULL,
    dropoff_location character varying(120) NOT NULL,
    pickup_point_id integer,
    route_id integer,
    type_id integer NOT NULL,
    driver_id integer,
    vehicle_id integer,
    scheduled_for timestamp without time zone,
    distance_km numeric(5,1) NOT NULL,
    estimated_fare numeric(8,2) NOT NULL,
    final_fare numeric(8,2),
    status character varying(12) DEFAULT 'Requested'::character varying NOT NULL,
    requested_at timestamp without time zone DEFAULT now() NOT NULL,
    accepted_at timestamp without time zone,
    started_at timestamp without time zone,
    completed_at timestamp without time zone,
    cancelled_at timestamp without time zone,
    cancel_reason character varying(150),
    CONSTRAINT rides_check CHECK ((((status)::text = ANY ((ARRAY['Requested'::character varying, 'Cancelled'::character varying])::text[])) OR ((driver_id IS NOT NULL) AND (vehicle_id IS NOT NULL)))),
    CONSTRAINT rides_check1 CHECK ((((status)::text <> 'Completed'::text) OR (final_fare IS NOT NULL))),
    CONSTRAINT rides_check2 CHECK (((accepted_at IS NULL) OR (accepted_at >= requested_at))),
    CONSTRAINT rides_check3 CHECK (((completed_at IS NULL) OR (completed_at >= started_at))),
    CONSTRAINT rides_distance_km_check CHECK ((distance_km > (0)::numeric)),
    CONSTRAINT rides_dropoff_location_check CHECK ((length(TRIM(BOTH FROM dropoff_location)) >= 2)),
    CONSTRAINT rides_estimated_fare_check CHECK ((estimated_fare >= (0)::numeric)),
    CONSTRAINT rides_final_fare_check CHECK ((final_fare >= (0)::numeric)),
    CONSTRAINT rides_pickup_location_check CHECK ((length(TRIM(BOTH FROM pickup_location)) >= 2)),
    CONSTRAINT rides_ride_code_check CHECK (((ride_code)::text ~ '^KK-[0-9]{5}$'::text)),
    CONSTRAINT rides_ride_type_check CHECK (((ride_type)::text = ANY ((ARRAY['Private'::character varying, 'Shared'::character varying])::text[]))),
    CONSTRAINT rides_status_check CHECK (((status)::text = ANY ((ARRAY['Requested'::character varying, 'Accepted'::character varying, 'In Progress'::character varying, 'Completed'::character varying, 'Cancelled'::character varying])::text[])))
);


ALTER TABLE public.rides OWNER TO postgres;

--
-- TOC entry 241 (class 1259 OID 34742)
-- Name: rides_ride_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.rides_ride_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.rides_ride_id_seq OWNER TO postgres;

--
-- TOC entry 5442 (class 0 OID 0)
-- Dependencies: 241
-- Name: rides_ride_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.rides_ride_id_seq OWNED BY public.rides.ride_id;


--
-- TOC entry 226 (class 1259 OID 34530)
-- Name: routes; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.routes (
    route_id integer NOT NULL,
    campus_id integer NOT NULL,
    zone_id integer NOT NULL,
    distance_km numeric(5,1) NOT NULL,
    CONSTRAINT routes_distance_km_check CHECK ((distance_km > (0)::numeric))
);


ALTER TABLE public.routes OWNER TO postgres;

--
-- TOC entry 225 (class 1259 OID 34529)
-- Name: routes_route_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.routes_route_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.routes_route_id_seq OWNER TO postgres;

--
-- TOC entry 5443 (class 0 OID 0)
-- Dependencies: 225
-- Name: routes_route_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.routes_route_id_seq OWNED BY public.routes.route_id;


--
-- TOC entry 256 (class 1259 OID 34990)
-- Name: sms_outbox; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.sms_outbox (
    sms_id integer NOT NULL,
    user_id integer NOT NULL,
    ride_id integer,
    message character varying(320) NOT NULL,
    status character varying(8) DEFAULT 'Queued'::character varying NOT NULL,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT sms_outbox_status_check CHECK (((status)::text = ANY ((ARRAY['Queued'::character varying, 'Sent'::character varying])::text[])))
);


ALTER TABLE public.sms_outbox OWNER TO postgres;

--
-- TOC entry 255 (class 1259 OID 34989)
-- Name: sms_outbox_sms_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.sms_outbox_sms_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.sms_outbox_sms_id_seq OWNER TO postgres;

--
-- TOC entry 5444 (class 0 OID 0)
-- Dependencies: 255
-- Name: sms_outbox_sms_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.sms_outbox_sms_id_seq OWNED BY public.sms_outbox.sms_id;


--
-- TOC entry 231 (class 1259 OID 34589)
-- Name: users; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.users (
    user_id integer NOT NULL,
    full_name character varying(80) NOT NULL,
    phone character varying(9) NOT NULL,
    email character varying(80),
    password_hash character(64) NOT NULL,
    role character varying(12) NOT NULL,
    campus_id integer,
    account_status character varying(10) DEFAULT 'Active'::character varying NOT NULL,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    CONSTRAINT users_account_status_check CHECK (((account_status)::text = ANY ((ARRAY['Active'::character varying, 'Suspended'::character varying])::text[]))),
    CONSTRAINT users_email_check CHECK (((email)::text ~~ '%_@_%._%'::text)),
    CONSTRAINT users_phone_check CHECK (((phone)::text ~ '^0[0-9]{8}$'::text)),
    CONSTRAINT users_role_check CHECK (((role)::text = ANY ((ARRAY['Passenger'::character varying, 'Driver'::character varying, 'Coordinator'::character varying, 'Admin'::character varying])::text[])))
);


ALTER TABLE public.users OWNER TO postgres;

--
-- TOC entry 230 (class 1259 OID 34588)
-- Name: users_user_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.users_user_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.users_user_id_seq OWNER TO postgres;

--
-- TOC entry 5445 (class 0 OID 0)
-- Dependencies: 230
-- Name: users_user_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.users_user_id_seq OWNED BY public.users.user_id;


--
-- TOC entry 228 (class 1259 OID 34554)
-- Name: vehicle_types; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.vehicle_types (
    type_id integer NOT NULL,
    type_name character varying(20) NOT NULL,
    base_fare numeric(8,2) NOT NULL,
    per_km_rate numeric(8,2) NOT NULL,
    minimum_fare numeric(8,2) NOT NULL,
    max_passengers smallint NOT NULL,
    CONSTRAINT vehicle_types_base_fare_check CHECK ((base_fare >= (0)::numeric)),
    CONSTRAINT vehicle_types_max_passengers_check CHECK (((max_passengers >= 1) AND (max_passengers <= 8))),
    CONSTRAINT vehicle_types_minimum_fare_check CHECK ((minimum_fare >= (0)::numeric)),
    CONSTRAINT vehicle_types_per_km_rate_check CHECK ((per_km_rate >= (0)::numeric)),
    CONSTRAINT vehicle_types_type_name_check CHECK (((type_name)::text = ANY ((ARRAY['Kekeh'::character varying, 'Taxi'::character varying, 'Private Car'::character varying])::text[])))
);


ALTER TABLE public.vehicle_types OWNER TO postgres;

--
-- TOC entry 237 (class 1259 OID 34684)
-- Name: vehicles; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.vehicles (
    vehicle_id integer NOT NULL,
    registration_no character varying(12) NOT NULL,
    type_id integer NOT NULL,
    make_model character varying(40) NOT NULL,
    colour character varying(20) NOT NULL,
    supply_model character varying(15) NOT NULL,
    owner_id integer,
    roadworthy_expiry date NOT NULL,
    insurance_expiry date NOT NULL,
    approval_status character varying(10) DEFAULT 'Pending'::character varying NOT NULL,
    CONSTRAINT vehicles_approval_status_check CHECK (((approval_status)::text = ANY ((ARRAY['Pending'::character varying, 'Approved'::character varying, 'Rejected'::character varying])::text[]))),
    CONSTRAINT vehicles_check CHECK ((((supply_model)::text = 'Partnership'::text) = (owner_id IS NOT NULL)))
);


ALTER TABLE public.vehicles OWNER TO postgres;

--
-- TOC entry 262 (class 1259 OID 35072)
-- Name: v_available_drivers; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_available_drivers AS
 SELECT d.driver_id,
    u.full_name,
    u.phone,
    u.campus_id,
    d.rating_avg,
    d.rating_count,
    v.vehicle_id,
    v.registration_no,
    v.type_id,
    vt.type_name,
    vt.max_passengers,
    v.supply_model
   FROM ((((public.drivers d
     JOIN public.users u ON ((d.driver_id = u.user_id)))
     JOIN public.driver_assignments da ON (((d.driver_id = da.driver_id) AND (da.end_date IS NULL))))
     JOIN public.vehicles v ON ((da.vehicle_id = v.vehicle_id)))
     JOIN public.vehicle_types vt ON ((v.type_id = vt.type_id)))
  WHERE (((d.approval_status)::text = 'Approved'::text) AND d.is_online AND ((u.account_status)::text = 'Active'::text) AND ((v.approval_status)::text = 'Approved'::text) AND (v.insurance_expiry >= CURRENT_DATE) AND (v.roadworthy_expiry >= CURRENT_DATE) AND (NOT (EXISTS ( SELECT 1
           FROM public.rides r
          WHERE ((r.driver_id = d.driver_id) AND (((r.status)::text = 'In Progress'::text) OR (((r.status)::text = 'Accepted'::text) AND ((r.scheduled_for IS NULL) OR (r.scheduled_for <= (now() + '00:30:00'::interval))))))))));


ALTER VIEW public.v_available_drivers OWNER TO postgres;

--
-- TOC entry 264 (class 1259 OID 35082)
-- Name: v_commission_owed; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_commission_owed AS
 SELECT d.driver_id,
    u.full_name,
    u.phone,
    COALESCE(e.commission, (0)::numeric) AS total_commission,
    COALESCE(s.paid, (0)::numeric) AS total_settled,
    (COALESCE(e.commission, (0)::numeric) - COALESCE(s.paid, (0)::numeric)) AS balance_owed
   FROM (((public.drivers d
     JOIN public.users u ON ((d.driver_id = u.user_id)))
     LEFT JOIN ( SELECT r.driver_id,
            sum(re.company_amount) AS commission
           FROM (public.ride_earnings re
             JOIN public.rides r ON ((re.ride_id = r.ride_id)))
          WHERE ((re.model_name)::text = 'Independent'::text)
          GROUP BY r.driver_id) e ON ((e.driver_id = d.driver_id)))
     LEFT JOIN ( SELECT commission_settlements.driver_id,
            sum(commission_settlements.amount_paid) AS paid
           FROM public.commission_settlements
          GROUP BY commission_settlements.driver_id) s ON ((s.driver_id = d.driver_id)))
  WHERE ((d.employment_type)::text = 'Independent'::text);


ALTER VIEW public.v_commission_owed OWNER TO postgres;

--
-- TOC entry 263 (class 1259 OID 35077)
-- Name: v_departure_board; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_departure_board AS
 SELECT r.ride_id,
    r.ride_code,
    r.scheduled_for,
    public.fn_departure_slot(r.scheduled_for) AS slot,
    c.campus_code,
    r.pickup_location AS pickup,
    r.dropoff_location AS destination,
    vt.type_name AS vehicle_type,
    COALESCE(v.registration_no, '-'::character varying) AS registration_no,
    COALESCE(du.full_name, 'Finding a driver'::character varying) AS driver_name,
    public.fn_seats_booked(r.ride_id) AS seats_booked,
    vt.max_passengers AS capacity,
    r.estimated_fare AS total_fare,
    round((r.estimated_fare / (GREATEST(public.fn_seats_booked(r.ride_id), 1))::numeric), 2) AS share_now,
    round((r.estimated_fare / (vt.max_passengers)::numeric), 2) AS share_if_full,
        CASE
            WHEN ((r.status)::text = 'In Progress'::text) THEN 'Departed'::text
            WHEN (((r.status)::text = 'Accepted'::text) AND (r.scheduled_for <= (now() + '00:30:00'::interval))) THEN 'Boarding'::text
            WHEN ((r.status)::text = 'Accepted'::text) THEN 'Driver confirmed'::text
            ELSE 'Finding a driver'::text
        END AS board_status,
    r.status
   FROM ((((public.rides r
     JOIN public.campuses c ON ((r.campus_id = c.campus_id)))
     JOIN public.vehicle_types vt ON ((r.type_id = vt.type_id)))
     LEFT JOIN public.vehicles v ON ((r.vehicle_id = v.vehicle_id)))
     LEFT JOIN public.users du ON ((r.driver_id = du.user_id)))
  WHERE (((r.ride_type)::text = 'Shared'::text) AND ((r.status)::text = ANY ((ARRAY['Requested'::character varying, 'Accepted'::character varying, 'In Progress'::character varying])::text[])) AND (r.scheduled_for >= (now() - '01:00:00'::interval)));


ALTER VIEW public.v_departure_board OWNER TO postgres;

--
-- TOC entry 265 (class 1259 OID 35087)
-- Name: v_driver_performance; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_driver_performance AS
 SELECT d.driver_id,
    u.full_name,
    u.phone,
    d.employment_type,
    d.approval_status,
    d.is_online,
    v.registration_no,
    vt.type_name AS vehicle_type,
    v.supply_model,
    d.rating_avg,
    d.rating_count,
    count(r.ride_id) FILTER (WHERE ((r.status)::text = 'Completed'::text)) AS completed_rides,
    count(r.ride_id) FILTER (WHERE ((r.status)::text = 'Cancelled'::text)) AS cancelled_rides,
    COALESCE(sum(re.gross_fare), (0)::numeric) AS fares_collected,
    COALESCE(sum(re.driver_amount), (0)::numeric) AS driver_earnings,
    ( SELECT count(*) AS count
           FROM (public.complaints cp
             JOIN public.rides r2 ON ((cp.ride_id = r2.ride_id)))
          WHERE (r2.driver_id = d.driver_id)) AS complaints,
    COALESCE(( SELECT co.balance_owed
           FROM public.v_commission_owed co
          WHERE (co.driver_id = d.driver_id)), (0)::numeric) AS commission_owed
   FROM ((((((public.drivers d
     JOIN public.users u ON ((d.driver_id = u.user_id)))
     LEFT JOIN public.driver_assignments da ON (((d.driver_id = da.driver_id) AND (da.end_date IS NULL))))
     LEFT JOIN public.vehicles v ON ((da.vehicle_id = v.vehicle_id)))
     LEFT JOIN public.vehicle_types vt ON ((v.type_id = vt.type_id)))
     LEFT JOIN public.rides r ON ((r.driver_id = d.driver_id)))
     LEFT JOIN public.ride_earnings re ON ((re.ride_id = r.ride_id)))
  GROUP BY d.driver_id, u.full_name, u.phone, d.employment_type, d.approval_status, d.is_online, v.registration_no, vt.type_name, v.supply_model, d.rating_avg, d.rating_count;


ALTER VIEW public.v_driver_performance OWNER TO postgres;

--
-- TOC entry 268 (class 1259 OID 35102)
-- Name: v_pending_approvals; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_pending_approvals AS
 SELECT 'Driver'::text AS item,
    d.driver_id AS item_id,
    u.full_name AS name,
    d.licence_no AS document,
    (u.created_at)::date AS submitted
   FROM (public.drivers d
     JOIN public.users u ON ((d.driver_id = u.user_id)))
  WHERE ((d.approval_status)::text = 'Pending'::text)
UNION ALL
 SELECT 'Vehicle'::text AS item,
    v.vehicle_id AS item_id,
    ((((((v.registration_no)::text || ' ('::text) || (vt.type_name)::text) || ', '::text) || (v.supply_model)::text) || ')'::text) AS name,
    ('Insurance to '::text || to_char((v.insurance_expiry)::timestamp with time zone, 'DD Mon YYYY'::text)) AS document,
    NULL::date AS submitted
   FROM (public.vehicles v
     JOIN public.vehicle_types vt ON ((v.type_id = vt.type_id)))
  WHERE ((v.approval_status)::text = 'Pending'::text);


ALTER VIEW public.v_pending_approvals OWNER TO postgres;

--
-- TOC entry 267 (class 1259 OID 35097)
-- Name: v_revenue_by_model; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_revenue_by_model AS
 SELECT (date_trunc('month'::text, r.completed_at))::date AS month,
    re.model_name,
    count(*) AS rides,
    sum(re.gross_fare) AS gross_fare,
    sum(re.driver_amount) AS to_drivers,
    sum(re.owner_amount) AS to_owners,
    sum(re.company_amount) AS to_kampuskar
   FROM (public.ride_earnings re
     JOIN public.rides r ON ((re.ride_id = r.ride_id)))
  GROUP BY (date_trunc('month'::text, r.completed_at)), re.model_name;


ALTER VIEW public.v_revenue_by_model OWNER TO postgres;

--
-- TOC entry 261 (class 1259 OID 35067)
-- Name: v_ride_details; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_ride_details AS
 SELECT r.ride_id,
    r.ride_code,
    r.ride_type,
    r.status,
    c.campus_code,
    r.pickup_location AS pickup,
    r.dropoff_location AS destination,
    r.distance_km,
    vt.type_name AS vehicle_type,
    v.registration_no,
    du.full_name AS driver_name,
    du.phone AS driver_phone,
    d.rating_avg AS driver_rating,
    r.scheduled_for,
    public.fn_departure_slot(r.scheduled_for) AS departure_slot,
    r.estimated_fare,
    r.final_fare,
    public.fn_seats_booked(r.ride_id) AS seats_booked,
    ( SELECT string_agg((u.full_name)::text, ', '::text ORDER BY (u.full_name)::text) AS string_agg
           FROM (public.ride_passengers rp
             JOIN public.users u ON ((rp.passenger_id = u.user_id)))
          WHERE (rp.ride_id = r.ride_id)) AS passengers,
    r.requested_at,
    r.accepted_at,
    r.started_at,
    r.completed_at,
    r.cancelled_at,
    r.cancel_reason,
    round((EXTRACT(epoch FROM (r.accepted_at - r.requested_at)) / (60)::numeric), 1) AS wait_minutes,
    r.driver_id,
    r.vehicle_id,
    r.type_id,
    r.campus_id,
    r.pickup_point_id,
    r.route_id
   FROM (((((public.rides r
     JOIN public.campuses c ON ((r.campus_id = c.campus_id)))
     JOIN public.vehicle_types vt ON ((r.type_id = vt.type_id)))
     LEFT JOIN public.vehicles v ON ((r.vehicle_id = v.vehicle_id)))
     LEFT JOIN public.drivers d ON ((r.driver_id = d.driver_id)))
     LEFT JOIN public.users du ON ((r.driver_id = du.user_id)));


ALTER VIEW public.v_ride_details OWNER TO postgres;

--
-- TOC entry 250 (class 1259 OID 34914)
-- Name: vehicle_expenses; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.vehicle_expenses (
    expense_id integer NOT NULL,
    vehicle_id integer NOT NULL,
    expense_date date NOT NULL,
    category character varying(15) NOT NULL,
    amount numeric(10,2) NOT NULL,
    notes character varying(120),
    CONSTRAINT vehicle_expenses_amount_check CHECK ((amount > (0)::numeric)),
    CONSTRAINT vehicle_expenses_category_check CHECK (((category)::text = ANY ((ARRAY['Fuel'::character varying, 'Maintenance'::character varying, 'Insurance'::character varying, 'Driver Pay'::character varying, 'Repairs'::character varying, 'Other'::character varying])::text[]))),
    CONSTRAINT vehicle_expenses_expense_date_check CHECK ((expense_date <= CURRENT_DATE))
);


ALTER TABLE public.vehicle_expenses OWNER TO postgres;

--
-- TOC entry 266 (class 1259 OID 35092)
-- Name: v_vehicle_monthly_profit; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_vehicle_monthly_profit AS
 WITH income AS (
         SELECT r.vehicle_id,
            (date_trunc('month'::text, r.completed_at))::date AS month,
            count(*) AS rides,
            sum(re.gross_fare) AS gross_fare,
            sum(re.owner_amount) AS owner_share,
            sum(re.company_amount) AS kampuskar_share
           FROM (public.ride_earnings re
             JOIN public.rides r ON ((re.ride_id = r.ride_id)))
          GROUP BY r.vehicle_id, (date_trunc('month'::text, r.completed_at))
        ), costs AS (
         SELECT vehicle_expenses.vehicle_id,
            (date_trunc('month'::text, (vehicle_expenses.expense_date)::timestamp with time zone))::date AS month,
            sum(vehicle_expenses.amount) AS expenses
           FROM public.vehicle_expenses
          GROUP BY vehicle_expenses.vehicle_id, (date_trunc('month'::text, (vehicle_expenses.expense_date)::timestamp with time zone))
        )
 SELECT v.registration_no,
    vt.type_name,
    v.supply_model,
    COALESCE(i.month, c.month) AS month,
    COALESCE(i.rides, (0)::bigint) AS rides,
    COALESCE(i.gross_fare, (0)::numeric) AS gross_fare,
    COALESCE(i.owner_share, (0)::numeric) AS owner_share,
    COALESCE(i.kampuskar_share, (0)::numeric) AS kampuskar_share,
    COALESCE(c.expenses, (0)::numeric) AS expenses,
    (COALESCE(i.kampuskar_share, (0)::numeric) - COALESCE(c.expenses, (0)::numeric)) AS profit
   FROM (((public.vehicles v
     JOIN public.vehicle_types vt ON ((v.type_id = vt.type_id)))
     JOIN income i ON ((i.vehicle_id = v.vehicle_id)))
     FULL JOIN costs c ON (((c.vehicle_id = i.vehicle_id) AND (c.month = i.month))))
  WHERE ((v.supply_model)::text = ANY ((ARRAY['Partnership'::character varying, 'Company'::character varying])::text[]));


ALTER VIEW public.v_vehicle_monthly_profit OWNER TO postgres;

--
-- TOC entry 249 (class 1259 OID 34913)
-- Name: vehicle_expenses_expense_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.vehicle_expenses_expense_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.vehicle_expenses_expense_id_seq OWNER TO postgres;

--
-- TOC entry 5446 (class 0 OID 0)
-- Dependencies: 249
-- Name: vehicle_expenses_expense_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.vehicle_expenses_expense_id_seq OWNED BY public.vehicle_expenses.expense_id;


--
-- TOC entry 235 (class 1259 OID 34667)
-- Name: vehicle_owners; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.vehicle_owners (
    owner_id integer NOT NULL,
    full_name character varying(80) NOT NULL,
    phone character varying(9) NOT NULL,
    agreement_ref character varying(20) NOT NULL,
    agreement_date date NOT NULL,
    CONSTRAINT vehicle_owners_phone_check CHECK (((phone)::text ~ '^0[0-9]{8}$'::text))
);


ALTER TABLE public.vehicle_owners OWNER TO postgres;

--
-- TOC entry 234 (class 1259 OID 34666)
-- Name: vehicle_owners_owner_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.vehicle_owners_owner_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.vehicle_owners_owner_id_seq OWNER TO postgres;

--
-- TOC entry 5447 (class 0 OID 0)
-- Dependencies: 234
-- Name: vehicle_owners_owner_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.vehicle_owners_owner_id_seq OWNED BY public.vehicle_owners.owner_id;


--
-- TOC entry 227 (class 1259 OID 34553)
-- Name: vehicle_types_type_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.vehicle_types_type_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.vehicle_types_type_id_seq OWNER TO postgres;

--
-- TOC entry 5448 (class 0 OID 0)
-- Dependencies: 227
-- Name: vehicle_types_type_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.vehicle_types_type_id_seq OWNED BY public.vehicle_types.type_id;


--
-- TOC entry 236 (class 1259 OID 34683)
-- Name: vehicles_vehicle_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.vehicles_vehicle_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.vehicles_vehicle_id_seq OWNER TO postgres;

--
-- TOC entry 5449 (class 0 OID 0)
-- Dependencies: 236
-- Name: vehicles_vehicle_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.vehicles_vehicle_id_seq OWNED BY public.vehicles.vehicle_id;


--
-- TOC entry 224 (class 1259 OID 34518)
-- Name: zones; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zones (
    zone_id integer NOT NULL,
    zone_name character varying(40) NOT NULL,
    city character varying(30) NOT NULL
);


ALTER TABLE public.zones OWNER TO postgres;

--
-- TOC entry 223 (class 1259 OID 34517)
-- Name: zones_zone_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zones_zone_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.zones_zone_id_seq OWNER TO postgres;

--
-- TOC entry 5450 (class 0 OID 0)
-- Dependencies: 223
-- Name: zones_zone_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zones_zone_id_seq OWNED BY public.zones.zone_id;


--
-- TOC entry 5019 (class 2604 OID 35018)
-- Name: audit_log log_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.audit_log ALTER COLUMN log_id SET DEFAULT nextval('public.audit_log_log_id_seq'::regclass);


--
-- TOC entry 4979 (class 2604 OID 34481)
-- Name: campuses campus_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.campuses ALTER COLUMN campus_id SET DEFAULT nextval('public.campuses_campus_id_seq'::regclass);


--
-- TOC entry 5007 (class 2604 OID 34887)
-- Name: commission_settlements settlement_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.commission_settlements ALTER COLUMN settlement_id SET DEFAULT nextval('public.commission_settlements_settlement_id_seq'::regclass);


--
-- TOC entry 5013 (class 2604 OID 34958)
-- Name: complaints complaint_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.complaints ALTER COLUMN complaint_id SET DEFAULT nextval('public.complaints_complaint_id_seq'::regclass);


--
-- TOC entry 4996 (class 2604 OID 34723)
-- Name: driver_assignments assignment_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.driver_assignments ALTER COLUMN assignment_id SET DEFAULT nextval('public.driver_assignments_assignment_id_seq'::regclass);


--
-- TOC entry 5004 (class 2604 OID 34836)
-- Name: payments payment_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments ALTER COLUMN payment_id SET DEFAULT nextval('public.payments_payment_id_seq'::regclass);


--
-- TOC entry 4981 (class 2604 OID 34502)
-- Name: pickup_points point_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.pickup_points ALTER COLUMN point_id SET DEFAULT nextval('public.pickup_points_point_id_seq'::regclass);


--
-- TOC entry 5022 (class 2604 OID 35033)
-- Name: places place_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.places ALTER COLUMN place_id SET DEFAULT nextval('public.places_place_id_seq'::regclass);


--
-- TOC entry 5011 (class 2604 OID 34937)
-- Name: ratings rating_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ratings ALTER COLUMN rating_id SET DEFAULT nextval('public.ratings_rating_id_seq'::regclass);


--
-- TOC entry 4997 (class 2604 OID 34746)
-- Name: rides ride_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides ALTER COLUMN ride_id SET DEFAULT nextval('public.rides_ride_id_seq'::regclass);


--
-- TOC entry 4984 (class 2604 OID 34533)
-- Name: routes route_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.routes ALTER COLUMN route_id SET DEFAULT nextval('public.routes_route_id_seq'::regclass);


--
-- TOC entry 5016 (class 2604 OID 34993)
-- Name: sms_outbox sms_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sms_outbox ALTER COLUMN sms_id SET DEFAULT nextval('public.sms_outbox_sms_id_seq'::regclass);


--
-- TOC entry 4986 (class 2604 OID 34592)
-- Name: users user_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.users ALTER COLUMN user_id SET DEFAULT nextval('public.users_user_id_seq'::regclass);


--
-- TOC entry 5010 (class 2604 OID 34917)
-- Name: vehicle_expenses expense_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_expenses ALTER COLUMN expense_id SET DEFAULT nextval('public.vehicle_expenses_expense_id_seq'::regclass);


--
-- TOC entry 4993 (class 2604 OID 34670)
-- Name: vehicle_owners owner_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_owners ALTER COLUMN owner_id SET DEFAULT nextval('public.vehicle_owners_owner_id_seq'::regclass);


--
-- TOC entry 4985 (class 2604 OID 34557)
-- Name: vehicle_types type_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_types ALTER COLUMN type_id SET DEFAULT nextval('public.vehicle_types_type_id_seq'::regclass);


--
-- TOC entry 4994 (class 2604 OID 34687)
-- Name: vehicles vehicle_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicles ALTER COLUMN vehicle_id SET DEFAULT nextval('public.vehicles_vehicle_id_seq'::regclass);


--
-- TOC entry 4983 (class 2604 OID 34521)
-- Name: zones zone_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zones ALTER COLUMN zone_id SET DEFAULT nextval('public.zones_zone_id_seq'::regclass);


--
-- TOC entry 5425 (class 0 OID 35015)
-- Dependencies: 258
-- Data for Name: audit_log; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.audit_log (log_id, table_name, record_id, action, old_value, new_value, changed_by, changed_at) FROM stdin;
1	rides	67	RIDE STATUS	KK-00067: Requested	KK-00067: Accepted	postgres	2026-12-05 09:23:17.94656
2	rides	67	RIDE STATUS	KK-00067: Accepted	KK-00067: In Progress	postgres	2026-12-05 09:23:17.975619
3	rides	67	RIDE STATUS	KK-00067: In Progress	KK-00067: Completed	postgres	2026-12-05 09:23:17.977284
4	drivers	5	TAKEN OFFLINE	Safety complaint received	Waiting for investigation	postgres	2026-12-05 09:23:17.99254
5	drivers	13	DRIVER APPROVAL	Pending	Approved	postgres	2026-12-05 09:23:18.003234
6	rides	70	RIDE STATUS	KK-00070: Requested	KK-00070: Accepted	postgres	2026-12-05 09:54:43.720398
7	drivers	53	DRIVER APPROVAL	Pending	Approved	postgres	2026-12-06 16:24:40.115897
8	drivers	14	DRIVER APPROVAL	Suspended	Approved	postgres	2026-12-06 16:25:01.931942
9	rides	71	RIDE STATUS	KK-00071: Requested	KK-00071: Accepted	postgres	2026-12-06 16:27:18.844087
10	rides	71	RIDE STATUS	KK-00071: Accepted	KK-00071: In Progress	postgres	2026-12-06 16:38:23.680755
11	rides	71	RIDE STATUS	KK-00071: In Progress	KK-00071: Completed	postgres	2026-12-06 16:38:31.813422
12	rides	74	RIDE STATUS	KK-00074: Requested	KK-00074: Accepted	postgres	2026-12-07 08:25:32.458442
\.


--
-- TOC entry 5387 (class 0 OID 34478)
-- Dependencies: 220
-- Data for Name: campuses; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.campuses (campus_id, campus_code, campus_name, city, status, launch_phase) FROM stdin;
1	LUCT	Limkokwing University of Creative Technology	Freetown	Pilot	2
2	FBC	Fourah Bay College	Freetown	Active	3
3	IPAM	Institute of Public Administration and Management	Freetown	Active	3
4	COMAHS	College of Medicine and Allied Health Sciences	Freetown	Active	3
5	MMTU	Milton Margai Technical University	Freetown	Active	3
6	NUBO	Njala University Bo Campus	Bo	Active	4
7	ETU	Eastern Technical University	Kenema	Active	4
8	UNIMAK	University of Makeni	Makeni	Active	4
\.


--
-- TOC entry 5415 (class 0 OID 34884)
-- Dependencies: 248
-- Data for Name: commission_settlements; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.commission_settlements (settlement_id, driver_id, week_start, week_end, amount_due, amount_paid, method, reference, status, settled_at) FROM stdin;
1	4	2026-11-02	2026-11-08	6.90	6.90	Orange Money	OM2611024	Settled	2026-11-09 10:00:00
2	4	2026-11-09	2026-11-15	9.60	9.60	Orange Money	OM2611094	Settled	2026-11-16 10:00:00
3	4	2026-11-16	2026-11-22	9.45	9.45	Orange Money	OM2611164	Settled	2026-11-23 10:00:00
5	5	2026-11-02	2026-11-08	19.00	19.00	Orange Money	OM2611025	Settled	2026-11-09 10:00:00
6	5	2026-11-30	2026-12-06	10.25	0.00	\N	\N	Pending	\N
7	6	2026-11-02	2026-11-08	2.75	2.75	Orange Money	OM2611026	Settled	2026-11-09 10:00:00
8	6	2026-11-09	2026-11-15	3.75	3.75	Orange Money	OM2611096	Settled	2026-11-16 10:00:00
10	6	2026-11-30	2026-12-06	15.75	0.00	\N	\N	Pending	\N
11	7	2026-11-02	2026-11-08	14.60	14.60	Orange Money	OM2611027	Settled	2026-11-09 10:00:00
12	7	2026-11-09	2026-11-15	9.00	9.00	Orange Money	OM2611097	Settled	2026-11-16 10:00:00
13	7	2026-11-16	2026-11-22	20.10	20.10	Orange Money	OM2611167	Settled	2026-11-23 10:00:00
14	8	2026-11-09	2026-11-15	3.45	3.45	Orange Money	OM2611098	Settled	2026-11-16 10:00:00
15	8	2026-11-16	2026-11-22	2.55	2.55	Orange Money	OM2611168	Settled	2026-11-23 10:00:00
17	8	2026-11-30	2026-12-06	6.15	0.00	\N	\N	Pending	\N
18	14	2026-11-02	2026-11-08	13.50	13.50	Orange Money	OM26110214	Settled	2026-11-09 10:00:00
19	14	2026-11-09	2026-11-15	11.00	11.00	Orange Money	OM26110914	Settled	2026-11-16 10:00:00
4	4	2026-11-23	2026-11-29	11.40	0.00	\N	\N	Pending	\N
9	6	2026-11-23	2026-11-29	16.75	0.00	\N	\N	Pending	\N
16	8	2026-11-23	2026-11-29	3.15	0.00	\N	\N	Pending	\N
\.


--
-- TOC entry 5421 (class 0 OID 34955)
-- Dependencies: 254
-- Data for Name: complaints; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.complaints (complaint_id, ride_id, passenger_id, category, description, status, resolution, handled_by, created_at, resolved_at) FROM stdin;
1	5	19	Safety	Driver was speeding and overtaking on Wilkinson Road at night.	Resolved	Investigated with the driver and other passengers; driver suspended pending retraining.	2	2026-11-05 21:40:00	2026-11-08 15:00:00
2	9	20	Safety	Driver used his phone while driving and ignored my request to slow down.	Resolved	Second safety complaint confirmed; account suspended.	2	2026-11-12 18:10:00	2026-11-13 10:30:00
3	8	15	Fare	I was asked to pay more than the fare shown in the app.	Resolved	Driver reminded that only the app fare may be charged; difference refunded.	2	2026-11-10 13:00:00	2026-11-11 09:00:00
4	26	19	Lost Item	I left my phone charger in the taxi.	Resolved	Driver returned the charger to the Main Gate pickup point.	2	2026-11-19 20:15:00	2026-11-20 08:30:00
5	54	20	Driver Conduct	Driver refused to stop at the agreed drop-off point.	Investigating	\N	2	2026-12-01 17:45:00	\N
6	57	18	Vehicle Condition	Back door of the kekeh does not close properly.	Open	\N	\N	2026-12-02 12:50:00	\N
7	\N	19	App Problem	The fare estimate did not load when I had weak mobile data.	Investigating	\N	2	2026-12-03 08:20:00	\N
8	67	22	Safety	Driver did not stop fully at the junction.	Dismissed	Dash camera checked: the driver stopped correctly.	2	2026-12-05 09:23:17.99254	2026-12-05 09:23:18.000228
\.


--
-- TOC entry 5406 (class 0 OID 34720)
-- Dependencies: 239
-- Data for Name: driver_assignments; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.driver_assignments (assignment_id, driver_id, vehicle_id, start_date, end_date) FROM stdin;
1	11	9	2026-10-01	2026-10-31
2	4	1	2026-10-15	\N
4	6	3	2026-10-15	\N
5	7	4	2026-10-15	\N
7	9	6	2026-10-15	\N
8	10	7	2026-10-15	\N
9	11	8	2026-11-01	\N
10	12	9	2026-10-15	\N
11	13	10	2026-10-15	\N
12	14	11	2026-10-15	\N
13	29	13	2026-11-28	\N
14	30	14	2026-11-28	\N
15	31	15	2026-11-28	\N
16	32	16	2026-11-28	\N
17	33	17	2026-11-28	\N
18	34	18	2026-11-28	\N
19	35	19	2026-11-28	\N
20	36	20	2026-11-28	\N
21	37	21	2026-11-28	\N
22	38	22	2026-11-28	\N
23	39	23	2026-11-28	\N
24	40	24	2026-11-28	\N
25	41	25	2026-11-28	\N
26	42	26	2026-11-28	\N
3	5	2	2026-10-15	2026-12-06
6	8	5	2026-10-15	2026-12-06
27	8	2	2026-12-06	2026-12-06
28	53	2	2026-12-06	2026-12-06
29	53	2	2026-12-06	\N
\.


--
-- TOC entry 5400 (class 0 OID 34632)
-- Dependencies: 233
-- Data for Name: drivers; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.drivers (driver_id, licence_no, licence_expiry, employment_type, approval_status, approved_by, approved_at, is_online, rating_avg, rating_count) FROM stdin;
29	SL-DL-300001	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
30	SL-DL-300002	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
31	SL-DL-300003	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
32	SL-DL-300004	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
33	SL-DL-300005	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
34	SL-DL-300006	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
35	SL-DL-300007	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
36	SL-DL-300008	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
37	SL-DL-300009	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
38	SL-DL-300010	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
39	SL-DL-300011	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
40	SL-DL-300012	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
41	SL-DL-300013	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
42	SL-DL-300014	2028-12-31	Independent	Approved	1	2026-11-28 11:00:00	t	0.00	0
4	SL-DL-118204	2028-03-31	Independent	Approved	1	2026-10-12 11:00:00	t	4.14	7
6	SL-DL-109932	2027-06-30	Independent	Approved	1	2026-10-12 11:00:00	t	4.33	3
7	SL-DL-131406	2029-01-31	Independent	Approved	1	2026-10-12 11:00:00	t	4.33	3
8	SL-DL-125818	2027-09-30	Independent	Approved	1	2026-10-12 11:00:00	t	4.50	2
9	SL-DL-114420	2028-07-31	Employed	Approved	1	2026-10-12 11:00:00	t	4.25	4
10	SL-DL-127765	2027-12-31	Employed	Approved	1	2026-10-12 11:00:00	f	4.60	5
11	SL-DL-103391	2028-05-31	Employed	Approved	1	2026-10-12 11:00:00	t	4.45	20
12	SL-DL-133017	2029-04-30	Employed	Approved	1	2026-10-12 11:00:00	f	4.00	1
5	SL-DL-120577	2027-11-30	Independent	Approved	1	2026-10-12 11:00:00	t	4.71	7
13	SL-DL-140052	2028-10-31	Independent	Approved	1	2026-12-05 09:23:18.003234	f	0.00	0
53	AWM 244	2027-12-31	Independent	Approved	1	2026-12-06 16:24:40.115897	f	0.00	0
14	SL-DL-099870	2027-02-28	Independent	Approved	1	2026-12-06 16:25:01.931942	f	2.00	2
\.


--
-- TOC entry 5399 (class 0 OID 34617)
-- Dependencies: 232
-- Data for Name: passengers; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.passengers (passenger_id, university_id, category) FROM stdin;
15	905005866	Student
16	905004120	Student
17	905003377	Student
18	905006201	Student
19	905002945	Student
20	905005512	Student
21	905001888	Student
22	905006740	Student
23	905004467	Student
24	905003019	Student
25	LUCT-L-0142	Lecturer
26	LUCT-L-0217	Lecturer
27	LUCT-S-0088	Staff
28	LUCT-S-0131	Staff
43	FBC-26-0412	Student
44	IPAM-26-0233	Student
45	COMAHS-26-0158	Student
46	MMTU-26-0377	Student
47	NUBO-26-0091	Student
48	ETU-26-0120	Student
49	UNIMAK-26-0264	Student
50	\N	Student
51	905002225	Student
52	905006326	Student
54	\N	Student
55	\N	Student
\.


--
-- TOC entry 5412 (class 0 OID 34833)
-- Dependencies: 245
-- Data for Name: payments; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.payments (payment_id, ride_id, passenger_id, amount, method, paid_at) FROM stdin;
1	1	23	33.00	Cash	2026-11-02 09:08:00
2	3	28	38.33	Cash	2026-11-02 17:56:00
3	3	19	38.33	Cash	2026-11-02 17:56:00
4	3	24	38.33	Cash	2026-11-02 17:56:00
5	4	17	75.00	Orange Money	2026-11-03 21:09:00
6	5	19	125.00	Cash	2026-11-03 18:24:00
7	6	18	105.00	Cash	2026-11-04 14:20:00
8	7	27	68.33	Orange Money	2026-11-04 12:34:00
9	7	28	68.33	Cash	2026-11-04 12:34:00
10	7	24	68.33	Cash	2026-11-04 12:34:00
11	8	15	55.00	Cash	2026-11-05 22:27:00
12	9	20	145.00	Cash	2026-11-05 13:09:00
13	10	15	292.00	Cash	2026-11-06 09:15:00
14	11	26	175.00	Cash	2026-11-06 12:35:00
15	12	17	68.33	Cash	2026-11-06 12:29:00
16	12	19	68.33	Cash	2026-11-06 12:29:00
17	12	24	68.33	Cash	2026-11-06 12:29:00
18	13	22	85.00	Afrimoney	2026-11-07 08:32:00
19	14	27	55.00	Orange Money	2026-11-09 17:29:00
20	15	19	63.00	Cash	2026-11-09 17:32:00
21	16	19	34.50	Cash	2026-11-09 14:58:00
22	16	15	34.50	Cash	2026-11-09 14:58:00
23	17	25	45.00	Afrimoney	2026-11-10 12:39:00
24	18	15	115.00	Cash	2026-11-10 12:26:00
25	19	18	95.00	Cash	2026-11-11 11:55:00
26	20	22	180.00	Cash	2026-11-11 08:21:00
27	21	17	68.33	Cash	2026-11-11 15:20:00
28	21	20	68.33	Cash	2026-11-11 15:20:00
29	21	21	68.33	Cash	2026-11-11 15:20:00
30	22	22	75.00	Cash	2026-11-12 11:14:00
31	23	16	105.00	Cash	2026-11-12 08:37:00
32	24	27	69.00	Cash	2026-11-13 19:43:00
33	25	17	87.50	Orange Money	2026-11-13 21:12:00
34	25	19	87.50	Orange Money	2026-11-13 21:12:00
35	26	19	123.00	Cash	2026-11-14 08:25:00
36	27	16	185.00	Cash	2026-11-16 19:30:00
37	28	16	43.50	Cash	2026-11-16 21:20:00
38	28	17	43.50	Cash	2026-11-16 21:20:00
39	29	25	51.00	Cash	2026-11-17 20:06:00
40	30	28	264.00	Cash	2026-11-17 16:08:00
41	31	23	110.00	Cash	2026-11-18 18:42:00
42	32	28	34.50	Cash	2026-11-18 12:06:00
43	32	15	34.50	Cash	2026-11-18 12:06:00
44	33	19	205.00	Afrimoney	2026-11-19 19:21:00
45	34	21	145.00	Cash	2026-11-20 10:20:00
46	35	28	292.00	Cash	2026-11-20 11:37:00
47	36	28	58.33	Orange Money	2026-11-20 15:29:00
48	36	26	58.33	Cash	2026-11-20 15:29:00
49	36	20	58.33	Cash	2026-11-20 15:29:00
50	37	26	33.00	Cash	2026-11-21 08:09:00
51	38	20	63.00	Cash	2026-11-21 10:07:00
52	39	20	115.00	Cash	2026-11-23 19:16:00
53	40	15	45.00	Orange Money	2026-11-23 07:42:00
54	41	17	57.50	Orange Money	2026-11-23 18:11:00
55	41	19	57.50	Orange Money	2026-11-23 18:11:00
56	42	26	205.00	Afrimoney	2026-11-24 13:47:00
57	44	17	105.00	Cash	2026-11-25 11:30:00
58	45	18	51.00	Afrimoney	2026-11-25 21:32:00
59	46	27	52.50	Cash	2026-11-25 12:20:00
60	46	18	52.50	Cash	2026-11-25 12:20:00
61	47	19	152.00	Orange Money	2026-11-26 17:59:00
62	48	26	123.00	Cash	2026-11-27 17:19:00
63	49	20	115.00	Cash	2026-11-27 14:21:00
64	50	22	48.33	Cash	2026-11-27 15:13:00
65	50	21	48.33	Cash	2026-11-27 15:13:00
66	50	24	48.33	Orange Money	2026-11-27 15:13:00
67	51	16	63.00	Cash	2026-11-28 17:27:00
68	52	28	175.00	Cash	2026-11-28 22:01:00
69	53	21	95.00	Cash	2026-11-30 10:11:00
70	54	20	105.00	Cash	2026-11-30 18:25:00
71	55	25	48.33	Afrimoney	2026-11-30 12:09:00
72	55	19	48.33	Cash	2026-11-30 12:09:00
73	55	26	48.33	Cash	2026-11-30 12:09:00
74	56	20	123.00	Cash	2026-12-01 19:43:00
75	67	22	85.00	Orange Money	2026-12-05 09:23:17.989025
\.


--
-- TOC entry 5389 (class 0 OID 34499)
-- Dependencies: 222
-- Data for Name: pickup_points; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.pickup_points (point_id, campus_id, point_name, description, is_standby) FROM stdin;
2	1	Car Park	Campus car park; standby point after evening and night classes	t
3	2	Main Gate	Main gate on Mount Aureol; drivers wait here	t
4	3	Main Gate	Main gate of IPAM; drivers wait here	t
5	4	Main Gate	Main gate of COMAHS; drivers wait here	t
6	5	Main Gate	Main gate of MMTU; drivers wait here	t
7	6	Main Gate	Main gate of Njala University Bo campus; drivers wait here	t
8	7	Main Gate	Main gate of Eastern Technical University; drivers wait here	t
9	8	Main Gate	Main gate of the University of Makeni; drivers wait here	t
1	1	Main Gate	Main entrance; drivers queue on the left	t
\.


--
-- TOC entry 5427 (class 0 OID 35030)
-- Dependencies: 260
-- Data for Name: places; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.places (place_id, place_key, display_name, latitude, longitude, source, looked_up_at) FROM stdin;
1	limkokwing university of creative technology, freetown, sierra leone	Limkokwing University of Creative Technology, Regent Road, Hill Station Community, Hill Station, Freetown, Western Area Urban, Western Area, Sierra Leone	8.451206	-13.238394	OpenStreetMap	2026-12-05 09:49:57.980988
\.


--
-- TOC entry 5419 (class 0 OID 34934)
-- Dependencies: 252
-- Data for Name: ratings; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.ratings (rating_id, ride_id, passenger_id, stars, comment, created_at) FROM stdin;
1	1	23	5	\N	2026-11-02 09:32:00
2	3	28	5	\N	2026-11-02 18:57:00
3	3	24	4	\N	2026-11-02 20:05:00
4	4	17	4	A bit late but fine	2026-11-04 01:04:00
5	7	27	5	Arrived on time, thank you	2026-11-04 14:29:00
6	7	28	5	Arrived on time, thank you	2026-11-04 16:31:00
7	7	24	5	\N	2026-11-04 16:12:00
8	10	15	5	\N	2026-11-06 09:51:00
9	11	26	5	Arrived on time, thank you	2026-11-06 15:35:00
10	12	17	4	\N	2026-11-06 14:11:00
11	12	19	5	Great service after night class	2026-11-06 14:37:00
12	12	24	4	Good ride	2026-11-06 12:44:00
13	14	27	4	\N	2026-11-09 20:52:00
14	16	19	3	\N	2026-11-09 17:36:00
15	17	25	5	Arrived on time, thank you	2026-11-10 12:51:00
16	18	15	2	Driver was rushing in traffic	2026-11-10 13:29:00
17	19	18	4	\N	2026-11-11 14:33:00
18	21	20	5	Arrived on time, thank you	2026-11-11 19:07:00
19	21	21	5	\N	2026-11-11 18:52:00
20	23	16	2	Overtook dangerously	2026-11-12 10:15:00
21	25	17	5	Safe driving	2026-11-13 23:26:00
22	25	19	5	Great service after night class	2026-11-13 23:36:00
23	26	19	5	\N	2026-11-14 08:44:00
24	27	16	3	\N	2026-11-16 19:36:00
25	28	17	4	\N	2026-11-16 23:04:00
26	29	25	5	Very polite driver and quick pickup	2026-11-17 21:10:00
27	30	28	4	\N	2026-11-17 16:50:00
28	31	23	4	A bit late but fine	2026-11-18 21:06:00
29	32	15	3	\N	2026-11-18 13:55:00
30	33	19	5	Clean vehicle, smooth ride	2026-11-19 20:53:00
31	34	21	4	\N	2026-11-20 12:24:00
32	35	28	4	A bit late but fine	2026-11-20 14:00:00
33	36	28	4	Good ride	2026-11-20 15:45:00
34	36	26	5	Great service after night class	2026-11-20 18:43:00
35	36	20	4	Driver was friendly	2026-11-20 15:55:00
36	37	26	5	Safe driving	2026-11-21 08:31:00
37	38	20	5	Very polite driver and quick pickup	2026-11-21 12:06:00
38	40	15	4	A bit late but fine	2026-11-23 09:14:00
39	41	17	4	\N	2026-11-23 20:14:00
40	42	26	4	\N	2026-11-24 16:47:00
41	45	18	5	Arrived on time, thank you	2026-11-25 23:36:00
42	46	18	4	A bit late but fine	2026-11-25 13:52:00
43	50	22	3	Driver was friendly	2026-11-27 19:03:00
44	50	21	5	Clean vehicle, smooth ride	2026-11-27 15:42:00
45	50	24	5	\N	2026-11-27 17:53:00
46	53	21	3	\N	2026-11-30 13:26:00
47	54	20	5	Clean vehicle, smooth ride	2026-11-30 21:20:00
48	55	25	4	\N	2026-11-30 14:15:00
49	56	20	4	Driver was friendly	2026-12-01 20:25:00
50	57	18	4	A bit late but fine	2026-12-03 00:21:00
51	58	20	5	Safe driving	2026-12-02 22:58:00
52	58	26	5	Clean vehicle, smooth ride	2026-12-02 23:34:00
53	59	25	5	Safe driving	2026-12-03 19:46:00
54	67	22	5	Quick pickup at the main gate	2026-12-05 09:23:17.982537
\.


--
-- TOC entry 5396 (class 0 OID 34573)
-- Dependencies: 229
-- Data for Name: revenue_models; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.revenue_models (model_name, description, driver_pct, owner_pct, company_pct) FROM stdin;
Independent	Driver owns or operates the vehicle; KampusKar takes a 5% commission	95.00	0.00	5.00
Partnership	Owner receives 25% of fares; KampusKar keeps 75% and pays the driver and running costs	0.00	25.00	75.00
Company	KampusKar-owned fleet; KampusKar receives the full fare and pays all costs	0.00	0.00	100.00
\.


--
-- TOC entry 5413 (class 0 OID 34855)
-- Dependencies: 246
-- Data for Name: ride_earnings; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.ride_earnings (ride_id, model_name, gross_fare, driver_amount, owner_amount, company_amount, recorded_at) FROM stdin;
1	Independent	33.00	31.35	0.00	1.65	2026-11-02 09:08:00
3	Partnership	115.00	0.00	28.75	86.25	2026-11-02 17:56:00
4	Company	75.00	0.00	0.00	75.00	2026-11-03 21:09:00
5	Independent	125.00	118.75	0.00	6.25	2026-11-03 18:24:00
6	Independent	105.00	99.75	0.00	5.25	2026-11-04 14:20:00
7	Company	205.00	0.00	0.00	205.00	2026-11-04 12:34:00
8	Independent	55.00	52.25	0.00	2.75	2026-11-05 22:27:00
9	Independent	145.00	137.75	0.00	7.25	2026-11-05 13:09:00
10	Independent	292.00	277.40	0.00	14.60	2026-11-06 09:15:00
11	Independent	175.00	166.25	0.00	8.75	2026-11-06 12:35:00
12	Independent	205.00	194.75	0.00	10.25	2026-11-06 12:29:00
13	Company	85.00	0.00	0.00	85.00	2026-11-07 08:32:00
14	Company	55.00	0.00	0.00	55.00	2026-11-09 17:29:00
15	Partnership	63.00	0.00	15.75	47.25	2026-11-09 17:32:00
16	Independent	69.00	65.55	0.00	3.45	2026-11-09 14:58:00
17	Partnership	45.00	0.00	11.25	33.75	2026-11-10 12:39:00
18	Independent	115.00	109.25	0.00	5.75	2026-11-10 12:26:00
19	Company	95.00	0.00	0.00	95.00	2026-11-11 11:55:00
20	Independent	180.00	171.00	0.00	9.00	2026-11-11 08:21:00
21	Company	205.00	0.00	0.00	205.00	2026-11-11 15:20:00
22	Independent	75.00	71.25	0.00	3.75	2026-11-12 11:14:00
23	Independent	105.00	99.75	0.00	5.25	2026-11-12 08:37:00
24	Independent	69.00	65.55	0.00	3.45	2026-11-13 19:43:00
25	Company	175.00	0.00	0.00	175.00	2026-11-13 21:12:00
26	Independent	123.00	116.85	0.00	6.15	2026-11-14 08:25:00
27	Partnership	185.00	0.00	46.25	138.75	2026-11-16 19:30:00
28	Independent	87.00	82.65	0.00	4.35	2026-11-16 21:20:00
29	Independent	51.00	48.45	0.00	2.55	2026-11-17 20:06:00
30	Company	264.00	0.00	0.00	264.00	2026-11-17 16:08:00
31	Independent	110.00	104.50	0.00	5.50	2026-11-18 18:42:00
32	Independent	69.00	65.55	0.00	3.45	2026-11-18 12:06:00
33	Partnership	205.00	0.00	51.25	153.75	2026-11-19 19:21:00
34	Company	145.00	0.00	0.00	145.00	2026-11-20 10:20:00
35	Independent	292.00	277.40	0.00	14.60	2026-11-20 11:37:00
36	Company	175.00	0.00	0.00	175.00	2026-11-20 15:29:00
37	Independent	33.00	31.35	0.00	1.65	2026-11-21 08:09:00
38	Partnership	63.00	0.00	15.75	47.25	2026-11-21 10:07:00
39	Independent	115.00	109.25	0.00	5.75	2026-11-23 19:16:00
40	Partnership	45.00	0.00	11.25	33.75	2026-11-23 07:42:00
41	Company	115.00	0.00	0.00	115.00	2026-11-23 18:11:00
42	Company	205.00	0.00	0.00	205.00	2026-11-24 13:47:00
44	Independent	105.00	99.75	0.00	5.25	2026-11-25 11:30:00
45	Partnership	51.00	0.00	12.75	38.25	2026-11-25 21:32:00
46	Independent	105.00	99.75	0.00	5.25	2026-11-25 12:20:00
47	Company	152.00	0.00	0.00	152.00	2026-11-26 17:59:00
48	Independent	123.00	116.85	0.00	6.15	2026-11-27 17:19:00
49	Independent	115.00	109.25	0.00	5.75	2026-11-27 14:21:00
50	Company	145.00	0.00	0.00	145.00	2026-11-27 15:13:00
51	Independent	63.00	59.85	0.00	3.15	2026-11-28 17:27:00
52	Partnership	175.00	0.00	43.75	131.25	2026-11-28 22:01:00
53	Independent	95.00	90.25	0.00	4.75	2026-11-30 10:11:00
54	Independent	105.00	99.75	0.00	5.25	2026-11-30 18:25:00
55	Company	145.00	0.00	0.00	145.00	2026-11-30 12:09:00
56	Independent	123.00	116.85	0.00	6.15	2026-12-01 19:43:00
57	Partnership	123.00	0.00	30.75	92.25	2026-12-02 21:15:00
58	Independent	205.00	194.75	0.00	10.25	2026-12-02 21:36:00
59	Independent	115.00	109.25	0.00	5.75	2026-12-03 16:05:00
67	Independent	85.00	80.75	0.00	4.25	2026-12-05 09:23:17.977284
71	Independent	51.00	48.45	0.00	2.55	2026-12-06 16:38:31.813422
\.


--
-- TOC entry 5410 (class 0 OID 34807)
-- Dependencies: 243
-- Data for Name: ride_passengers; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.ride_passengers (ride_id, passenger_id, seats, fare_share, booked_at) FROM stdin;
1	23	1	33.00	2026-11-02 08:40:00
2	18	1	205.00	2026-11-02 18:30:00
3	28	1	38.33	2026-11-02 16:39:00
3	19	1	38.33	2026-11-02 16:42:00
3	24	1	38.33	2026-11-02 16:41:00
4	17	1	75.00	2026-11-03 20:20:00
5	19	1	125.00	2026-11-03 17:40:00
6	18	1	105.00	2026-11-04 13:20:00
7	27	1	68.33	2026-11-04 09:23:00
7	28	1	68.33	2026-11-04 09:28:00
7	24	1	68.33	2026-11-04 09:27:00
8	15	1	55.00	2026-11-05 21:50:00
9	20	1	145.00	2026-11-05 12:10:00
10	15	1	292.00	2026-11-06 08:00:00
11	26	1	175.00	2026-11-06 11:30:00
12	17	1	68.33	2026-11-06 09:53:00
12	19	1	68.33	2026-11-06 10:03:00
12	24	1	68.33	2026-11-06 10:01:00
13	22	1	85.00	2026-11-07 07:50:00
14	27	1	55.00	2026-11-09 17:00:00
15	19	1	63.00	2026-11-09 16:40:00
16	19	1	34.50	2026-11-09 13:16:00
16	15	1	34.50	2026-11-09 13:23:00
17	25	1	45.00	2026-11-10 12:10:00
18	15	1	115.00	2026-11-10 11:40:00
19	18	1	95.00	2026-11-11 11:10:00
20	22	1	180.00	2026-11-11 07:20:00
21	17	1	68.33	2026-11-11 13:11:00
21	20	1	68.33	2026-11-11 13:25:00
21	21	1	68.33	2026-11-11 13:25:00
22	22	1	75.00	2026-11-12 10:40:00
23	16	1	105.00	2026-11-12 08:00:00
24	27	1	69.00	2026-11-13 18:50:00
25	17	1	87.50	2026-11-13 18:28:00
25	19	1	87.50	2026-11-13 18:35:00
26	19	1	123.00	2026-11-14 07:10:00
27	16	1	185.00	2026-11-16 18:20:00
28	16	1	43.50	2026-11-16 17:41:00
28	17	1	43.50	2026-11-16 17:47:00
29	25	1	51.00	2026-11-17 19:30:00
30	28	1	264.00	2026-11-17 15:00:00
31	23	1	110.00	2026-11-18 18:10:00
32	28	1	34.50	2026-11-18 09:19:00
32	15	1	34.50	2026-11-18 09:25:00
33	19	1	205.00	2026-11-19 18:10:00
34	21	1	145.00	2026-11-20 09:30:00
35	28	1	292.00	2026-11-20 10:20:00
36	28	1	58.33	2026-11-20 13:10:00
36	26	1	58.33	2026-11-20 13:13:00
36	20	1	58.33	2026-11-20 13:14:00
37	26	1	33.00	2026-11-21 07:30:00
38	20	1	63.00	2026-11-21 09:20:00
39	20	1	115.00	2026-11-23 18:40:00
40	15	1	45.00	2026-11-23 07:10:00
41	17	1	57.50	2026-11-23 15:27:00
41	19	1	57.50	2026-11-23 15:28:00
42	26	1	205.00	2026-11-24 12:40:00
43	27	1	208.00	2026-11-24 17:30:00
44	17	1	105.00	2026-11-25 10:40:00
45	18	1	51.00	2026-11-25 20:50:00
46	27	1	52.50	2026-11-25 08:39:00
46	18	1	52.50	2026-11-25 08:43:00
47	19	1	152.00	2026-11-26 17:00:00
48	26	1	123.00	2026-11-27 16:10:00
49	20	1	115.00	2026-11-27 13:40:00
50	22	1	48.33	2026-11-27 11:43:00
50	21	1	48.33	2026-11-27 11:58:00
50	24	1	48.33	2026-11-27 12:13:00
51	16	1	63.00	2026-11-28 16:50:00
52	28	1	175.00	2026-11-28 21:00:00
53	21	1	95.00	2026-11-30 09:30:00
54	20	1	105.00	2026-11-30 17:50:00
55	25	1	48.33	2026-11-30 09:12:00
55	19	1	48.33	2026-11-30 09:19:00
55	26	1	48.33	2026-11-30 09:34:00
56	20	1	123.00	2026-12-01 18:40:00
57	18	1	123.00	2026-12-02 20:10:00
58	20	1	102.50	2026-12-02 18:19:00
58	26	1	102.50	2026-12-02 18:32:00
59	25	1	115.00	2026-12-03 15:20:00
60	15	1	102.50	2026-12-05 07:23:17.499844
60	18	1	102.50	2026-12-05 07:53:17.499844
61	20	1	69.00	2026-12-05 08:38:17.499844
62	16	1	48.33	2026-12-05 06:23:17.499844
62	21	1	48.33	2026-12-05 07:23:17.499844
62	24	1	48.33	2026-12-05 08:23:17.499844
63	25	1	180.00	2026-12-05 08:51:17.499844
64	22	1	63.00	2026-12-05 09:14:17.499844
65	17	1	85.00	2026-12-05 09:20:17.499844
67	22	1	85.00	2026-12-05 09:23:17.941382
68	17	1	105.00	2026-12-05 09:23:18.037875
69	21	1	70.00	2026-12-05 09:23:18.044237
70	50	1	105.00	2026-12-05 09:54:43.689201
66	18	1	21.25	2026-12-05 09:23:17.890517
66	19	1	21.25	2026-12-05 09:23:17.890517
66	20	1	21.25	2026-12-05 09:23:17.890517
66	54	1	21.25	2026-12-06 16:32:08.444814
71	54	1	51.00	2026-12-06 16:27:18.755826
72	22	1	85.00	2026-12-07 04:14:33.999321
73	55	1	105.00	2026-12-07 08:25:13.949069
74	55	1	175.00	2026-12-07 08:25:32.441563
75	15	1	105.00	2026-12-07 17:14:57.012513
\.


--
-- TOC entry 5409 (class 0 OID 34743)
-- Dependencies: 242
-- Data for Name: rides; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.rides (ride_id, ride_code, ride_type, campus_id, pickup_location, dropoff_location, pickup_point_id, route_id, type_id, driver_id, vehicle_id, scheduled_for, distance_km, estimated_fare, final_fare, status, requested_at, accepted_at, started_at, completed_at, cancelled_at, cancel_reason) FROM stdin;
1	KK-00001	Private	1	Car Park	Tower Hill	2	1	1	4	1	\N	3.0	33.00	33.00	Completed	2026-11-02 08:40:00	2026-11-02 08:45:00	2026-11-02 08:54:00	2026-11-02 09:08:00	\N	\N
2	KK-00002	Private	1	Car Park	Jui	2	11	2	\N	\N	\N	18.0	205.00	\N	Cancelled	2026-11-02 18:30:00	\N	\N	\N	2026-11-02 18:48:00	Passenger changed plans
3	KK-00003	Shared	1	Car Park	Lumley	2	6	2	9	6	2026-11-02 17:30:00	9.0	115.00	115.00	Completed	2026-11-02 16:39:00	2026-11-02 16:44:00	2026-11-02 17:30:00	2026-11-02 17:56:00	\N	\N
4	KK-00004	Private	1	Main Gate	Murray Town	1	2	2	11	8	\N	5.0	75.00	75.00	Completed	2026-11-03 20:20:00	2026-11-03 20:30:00	2026-11-03 20:39:00	2026-11-03 21:09:00	\N	\N
5	KK-00005	Private	1	Car Park	Aberdeen	2	7	2	14	11	\N	10.0	125.00	125.00	Completed	2026-11-03 17:40:00	2026-11-03 17:44:00	2026-11-03 17:48:00	2026-11-03 18:24:00	\N	\N
6	KK-00006	Private	1	Car Park	Calaba Town	2	10	1	4	1	\N	15.0	105.00	105.00	Completed	2026-11-04 13:20:00	2026-11-04 13:25:00	2026-11-04 13:35:00	2026-11-04 14:20:00	\N	\N
7	KK-00007	Shared	1	Main Gate	Jui	1	11	2	11	8	2026-11-04 11:30:00	18.0	205.00	205.00	Completed	2026-11-04 09:23:00	2026-11-04 09:32:00	2026-11-04 11:36:00	2026-11-04 12:34:00	\N	\N
8	KK-00008	Private	1	Car Park	Tower Hill	2	1	2	6	3	\N	3.0	55.00	55.00	Completed	2026-11-05 21:50:00	2026-11-05 21:54:00	2026-11-05 22:05:00	2026-11-05 22:27:00	\N	\N
9	KK-00009	Private	1	Car Park	Wellington	2	8	2	14	11	\N	12.0	145.00	145.00	Completed	2026-11-05 12:10:00	2026-11-05 12:13:00	2026-11-05 12:23:00	2026-11-05 13:09:00	\N	\N
10	KK-00010	Private	1	Main Gate	Jui	1	11	3	7	4	\N	18.0	292.00	292.00	Completed	2026-11-06 08:00:00	2026-11-06 08:07:00	2026-11-06 08:18:00	2026-11-06 09:15:00	\N	\N
11	KK-00011	Private	1	Car Park	Calaba Town	2	10	2	5	2	\N	15.0	175.00	175.00	Completed	2026-11-06 11:30:00	2026-11-06 11:39:00	2026-11-06 11:50:00	2026-11-06 12:35:00	\N	\N
12	KK-00012	Shared	1	Main Gate	Jui	1	11	2	5	2	2026-11-06 11:30:00	18.0	205.00	205.00	Completed	2026-11-06 09:53:00	2026-11-06 10:00:00	2026-11-06 11:31:00	2026-11-06 12:29:00	\N	\N
13	KK-00013	Private	1	Car Park	Congo Cross	2	3	2	11	8	\N	6.0	85.00	85.00	Completed	2026-11-07 07:50:00	2026-11-07 07:57:00	2026-11-07 08:09:00	2026-11-07 08:32:00	\N	\N
14	KK-00014	Private	1	Car Park	Tower Hill	2	1	2	11	8	\N	3.0	55.00	55.00	Completed	2026-11-09 17:00:00	2026-11-09 17:07:00	2026-11-09 17:12:00	2026-11-09 17:29:00	\N	\N
15	KK-00015	Private	1	Main Gate	Kissy	1	5	1	10	7	\N	8.0	63.00	63.00	Completed	2026-11-09 16:40:00	2026-11-09 16:47:00	2026-11-09 16:56:00	2026-11-09 17:32:00	\N	\N
16	KK-00016	Shared	1	Main Gate	Lumley	1	6	1	4	1	2026-11-09 14:30:00	9.0	69.00	69.00	Completed	2026-11-09 13:16:00	2026-11-09 13:23:00	2026-11-09 14:30:00	2026-11-09 14:58:00	\N	\N
17	KK-00017	Private	1	Car Park	Murray Town	2	2	1	10	7	\N	5.0	45.00	45.00	Completed	2026-11-10 12:10:00	2026-11-10 12:12:00	2026-11-10 12:20:00	2026-11-10 12:39:00	\N	\N
18	KK-00018	Private	1	Car Park	Lumley	2	6	2	14	11	\N	9.0	115.00	115.00	Completed	2026-11-10 11:40:00	2026-11-10 11:47:00	2026-11-10 11:56:00	2026-11-10 12:26:00	\N	\N
19	KK-00019	Private	1	Main Gate	Hill Station	1	4	2	11	8	\N	7.0	95.00	95.00	Completed	2026-11-11 11:10:00	2026-11-11 11:13:00	2026-11-11 11:25:00	2026-11-11 11:55:00	\N	\N
20	KK-00020	Private	1	Main Gate	Aberdeen	1	7	3	7	4	\N	10.0	180.00	180.00	Completed	2026-11-11 07:20:00	2026-11-11 07:28:00	2026-11-11 07:40:00	2026-11-11 08:21:00	\N	\N
21	KK-00021	Shared	1	Main Gate	Jui	1	11	2	11	8	2026-11-11 14:30:00	18.0	205.00	205.00	Completed	2026-11-11 13:11:00	2026-11-11 13:19:00	2026-11-11 14:30:00	2026-11-11 15:20:00	\N	\N
22	KK-00022	Private	1	Car Park	Murray Town	2	2	2	6	3	\N	5.0	75.00	75.00	Completed	2026-11-12 10:40:00	2026-11-12 10:45:00	2026-11-12 10:51:00	2026-11-12 11:14:00	\N	\N
23	KK-00023	Private	1	Main Gate	Kissy	1	5	2	14	11	\N	8.0	105.00	105.00	Completed	2026-11-12 08:00:00	2026-11-12 08:04:00	2026-11-12 08:13:00	2026-11-12 08:37:00	\N	\N
24	KK-00024	Private	1	Main Gate	Lumley	1	6	1	8	5	\N	9.0	69.00	69.00	Completed	2026-11-13 18:50:00	2026-11-13 18:56:00	2026-11-13 19:07:00	2026-11-13 19:43:00	\N	\N
25	KK-00025	Shared	1	Main Gate	Calaba Town	1	10	2	11	8	2026-11-13 20:30:00	15.0	175.00	175.00	Completed	2026-11-13 18:28:00	2026-11-13 18:31:00	2026-11-13 20:30:00	2026-11-13 21:12:00	\N	\N
26	KK-00026	Private	1	Car Park	Jui	2	11	1	4	1	\N	18.0	123.00	123.00	Completed	2026-11-14 07:10:00	2026-11-14 07:20:00	2026-11-14 07:27:00	2026-11-14 08:25:00	\N	\N
27	KK-00027	Private	1	Car Park	Goderich	2	9	2	9	6	\N	16.0	185.00	185.00	Completed	2026-11-16 18:20:00	2026-11-16 18:24:00	2026-11-16 18:34:00	2026-11-16 19:30:00	\N	\N
28	KK-00028	Shared	1	Main Gate	Wellington	1	8	1	4	1	2026-11-16 20:30:00	12.0	87.00	87.00	Completed	2026-11-16 17:41:00	2026-11-16 17:48:00	2026-11-16 20:35:00	2026-11-16 21:20:00	\N	\N
29	KK-00029	Private	1	Main Gate	Congo Cross	1	3	1	8	5	\N	6.0	51.00	51.00	Completed	2026-11-17 19:30:00	2026-11-17 19:40:00	2026-11-17 19:46:00	2026-11-17 20:06:00	\N	\N
30	KK-00030	Private	1	Main Gate	Goderich	1	9	3	12	9	\N	16.0	264.00	264.00	Completed	2026-11-17 15:00:00	2026-11-17 15:07:00	2026-11-17 15:19:00	2026-11-17 16:08:00	\N	\N
31	KK-00031	Private	1	Main Gate	Murray Town	1	2	3	7	4	\N	5.0	110.00	110.00	Completed	2026-11-18 18:10:00	2026-11-18 18:15:00	2026-11-18 18:24:00	2026-11-18 18:42:00	\N	\N
32	KK-00032	Shared	1	Main Gate	Lumley	1	6	1	4	1	2026-11-18 11:30:00	9.0	69.00	69.00	Completed	2026-11-18 09:19:00	2026-11-18 09:22:00	2026-11-18 11:31:00	2026-11-18 12:06:00	\N	\N
33	KK-00033	Private	1	Car Park	Jui	2	11	2	9	6	\N	18.0	205.00	205.00	Completed	2026-11-19 18:10:00	2026-11-19 18:16:00	2026-11-19 18:20:00	2026-11-19 19:21:00	\N	\N
34	KK-00034	Private	1	Car Park	Wellington	2	8	2	11	8	\N	12.0	145.00	145.00	Completed	2026-11-20 09:30:00	2026-11-20 09:32:00	2026-11-20 09:41:00	2026-11-20 10:20:00	\N	\N
35	KK-00035	Private	1	Main Gate	Jui	1	11	3	7	4	\N	18.0	292.00	292.00	Completed	2026-11-20 10:20:00	2026-11-20 10:25:00	2026-11-20 10:37:00	2026-11-20 11:37:00	\N	\N
36	KK-00036	Shared	1	Main Gate	Calaba Town	1	10	2	11	8	2026-11-20 14:30:00	15.0	175.00	175.00	Completed	2026-11-20 13:10:00	2026-11-20 13:20:00	2026-11-20 14:35:00	2026-11-20 15:29:00	\N	\N
37	KK-00037	Private	1	Main Gate	Tower Hill	1	1	1	4	1	\N	3.0	33.00	33.00	Completed	2026-11-21 07:30:00	2026-11-21 07:36:00	2026-11-21 07:46:00	2026-11-21 08:09:00	\N	\N
38	KK-00038	Private	1	Main Gate	Kissy	1	5	1	10	7	\N	8.0	63.00	63.00	Completed	2026-11-21 09:20:00	2026-11-21 09:28:00	2026-11-21 09:32:00	2026-11-21 10:07:00	\N	\N
39	KK-00039	Private	1	Car Park	Lumley	2	6	2	6	3	\N	9.0	115.00	115.00	Completed	2026-11-23 18:40:00	2026-11-23 18:42:00	2026-11-23 18:49:00	2026-11-23 19:16:00	\N	\N
40	KK-00040	Private	1	Main Gate	Murray Town	1	2	1	10	7	\N	5.0	45.00	45.00	Completed	2026-11-23 07:10:00	2026-11-23 07:17:00	2026-11-23 07:25:00	2026-11-23 07:42:00	\N	\N
41	KK-00041	Shared	1	Main Gate	Lumley	1	6	2	11	8	2026-11-23 17:30:00	9.0	115.00	115.00	Completed	2026-11-23 15:27:00	2026-11-23 15:31:00	2026-11-23 17:36:00	2026-11-23 18:11:00	\N	\N
42	KK-00042	Private	1	Main Gate	Jui	1	11	2	11	8	\N	18.0	205.00	205.00	Completed	2026-11-24 12:40:00	2026-11-24 12:48:00	2026-11-24 12:57:00	2026-11-24 13:47:00	\N	\N
43	KK-00043	Private	1	Main Gate	Wellington	1	8	3	7	4	\N	12.0	208.00	\N	Cancelled	2026-11-24 17:30:00	2026-11-24 17:38:00	\N	\N	2026-11-24 17:49:00	Passenger did not show up at the pickup point
44	KK-00044	Private	1	Main Gate	Kissy	1	5	2	6	3	\N	8.0	105.00	105.00	Completed	2026-11-25 10:40:00	2026-11-25 10:50:00	2026-11-25 11:00:00	2026-11-25 11:30:00	\N	\N
45	KK-00045	Private	1	Main Gate	Congo Cross	1	3	1	10	7	\N	6.0	51.00	51.00	Completed	2026-11-25 20:50:00	2026-11-25 21:01:00	2026-11-25 21:13:00	2026-11-25 21:32:00	\N	\N
46	KK-00046	Shared	1	Main Gate	Calaba Town	1	10	1	4	1	2026-11-25 11:30:00	15.0	105.00	105.00	Completed	2026-11-25 08:39:00	2026-11-25 08:48:00	2026-11-25 11:31:00	2026-11-25 12:20:00	\N	\N
47	KK-00047	Private	1	Car Park	Kissy	2	5	3	12	9	\N	8.0	152.00	152.00	Completed	2026-11-26 17:00:00	2026-11-26 17:11:00	2026-11-26 17:23:00	2026-11-26 17:59:00	\N	\N
48	KK-00048	Private	1	Main Gate	Jui	1	11	1	4	1	\N	18.0	123.00	123.00	Completed	2026-11-27 16:10:00	2026-11-27 16:18:00	2026-11-27 16:29:00	2026-11-27 17:19:00	\N	\N
49	KK-00049	Private	1	Main Gate	Lumley	1	6	2	6	3	\N	9.0	115.00	115.00	Completed	2026-11-27 13:40:00	2026-11-27 13:49:00	2026-11-27 13:54:00	2026-11-27 14:21:00	\N	\N
50	KK-00050	Shared	1	Main Gate	Wellington	1	8	2	11	8	2026-11-27 14:30:00	12.0	145.00	145.00	Completed	2026-11-27 11:43:00	2026-11-27 11:49:00	2026-11-27 14:35:00	2026-11-27 15:13:00	\N	\N
51	KK-00051	Private	1	Car Park	Kissy	2	5	1	8	5	\N	8.0	63.00	63.00	Completed	2026-11-28 16:50:00	2026-11-28 16:52:00	2026-11-28 17:01:00	2026-11-28 17:27:00	\N	\N
52	KK-00052	Private	1	Main Gate	Calaba Town	1	10	2	9	6	\N	15.0	175.00	175.00	Completed	2026-11-28 21:00:00	2026-11-28 21:10:00	2026-11-28 21:19:00	2026-11-28 22:01:00	\N	\N
53	KK-00053	Private	1	Main Gate	Hill Station	1	4	2	6	3	\N	7.0	95.00	95.00	Completed	2026-11-30 09:30:00	2026-11-30 09:32:00	2026-11-30 09:42:00	2026-11-30 10:11:00	\N	\N
54	KK-00054	Private	1	Main Gate	Kissy	1	5	2	6	3	\N	8.0	105.00	105.00	Completed	2026-11-30 17:50:00	2026-11-30 17:52:00	2026-11-30 17:58:00	2026-11-30 18:25:00	\N	\N
55	KK-00055	Shared	1	Car Park	Wellington	2	8	2	11	8	2026-11-30 11:30:00	12.0	145.00	145.00	Completed	2026-11-30 09:12:00	2026-11-30 09:14:00	2026-11-30 11:33:00	2026-11-30 12:09:00	\N	\N
56	KK-00056	Private	1	Main Gate	Jui	1	11	1	8	5	\N	18.0	123.00	123.00	Completed	2026-12-01 18:40:00	2026-12-01 18:44:00	2026-12-01 18:51:00	2026-12-01 19:43:00	\N	\N
57	KK-00057	Private	1	Car Park	Jui	2	11	1	10	7	\N	18.0	123.00	123.00	Completed	2026-12-02 20:10:00	2026-12-02 20:19:00	2026-12-02 20:25:00	2026-12-02 21:15:00	\N	\N
58	KK-00058	Shared	1	Car Park	Jui	2	11	2	5	2	2026-12-02 20:30:00	18.0	205.00	205.00	Completed	2026-12-02 18:19:00	2026-12-02 18:29:00	2026-12-02 20:35:00	2026-12-02 21:36:00	\N	\N
59	KK-00059	Private	1	Main Gate	Lumley	1	6	2	6	3	\N	9.0	115.00	115.00	Completed	2026-12-03 15:20:00	2026-12-03 15:28:00	2026-12-03 15:33:00	2026-12-03 16:05:00	\N	\N
60	KK-00060	Shared	1	Car Park	Jui	2	11	2	5	2	2026-12-05 11:30:00	18.0	205.00	\N	Accepted	2026-12-05 07:23:17.48931	2026-12-05 07:43:17.48931	\N	\N	\N	\N
61	KK-00061	Shared	1	Main Gate	Lumley	1	6	1	\N	\N	2026-12-05 14:30:00	9.0	69.00	\N	Requested	2026-12-05 08:38:17.48931	\N	\N	\N	\N	\N
62	KK-00062	Shared	1	Car Park	Wellington	2	8	2	11	8	2026-12-05 17:30:00	12.0	145.00	\N	Accepted	2026-12-05 06:23:17.48931	2026-12-05 06:33:17.48931	\N	\N	\N	\N
63	KK-00063	Private	1	Main Gate	Aberdeen	1	7	3	7	4	\N	10.0	180.00	\N	In Progress	2026-12-05 08:51:17.48931	2026-12-05 08:56:17.48931	2026-12-05 09:08:17.48931	\N	\N	\N
64	KK-00064	Private	1	Car Park	Kissy	2	5	1	8	5	\N	8.0	63.00	\N	Accepted	2026-12-05 09:14:17.48931	2026-12-05 09:19:17.48931	\N	\N	\N	\N
65	KK-00065	Private	1	Main Gate	Congo Cross	1	3	2	\N	\N	\N	6.0	85.00	\N	Requested	2026-12-05 09:20:17.48931	\N	\N	\N	\N	\N
66	KK-00066	Shared	1	Main Gate	Congo Cross	1	3	2	\N	\N	2026-12-07 14:30:00	6.0	85.00	\N	Requested	2026-12-05 09:23:17.890517	\N	\N	\N	\N	\N
67	KK-00067	Private	1	Main Gate	Congo Cross	1	3	2	5	2	\N	6.0	85.00	85.00	Completed	2026-12-05 09:23:17.941382	2026-12-05 09:23:17.94656	2026-12-05 09:23:17.975619	2026-12-05 09:23:17.977284	\N	\N
68	KK-00068	Private	1	Calaba Town	Limkokwing	1	10	1	\N	\N	\N	15.0	105.00	\N	Requested	2026-12-05 09:23:18.037875	\N	\N	\N	\N	\N
69	KK-00069	Private	1	Car Park	Hill Cot Road, house 12	\N	\N	2	\N	\N	\N	4.5	70.00	\N	Requested	2026-12-05 09:23:18.044237	\N	\N	\N	\N	\N
70	KK-00070	Private	1	Main Gate	Calaba Town	1	10	1	4	1	\N	15.0	105.00	\N	Accepted	2026-12-05 09:54:43.689201	2026-12-05 09:54:43.720398	\N	\N	\N	\N
71	KK-00071	Private	4	Main Gate	Lumley	5	29	1	33	17	\N	6.0	51.00	51.00	Completed	2026-12-06 16:27:18.755826	2026-12-06 16:27:18.844087	2026-12-06 16:38:23.680755	2026-12-06 16:38:31.813422	\N	\N
72	KK-00072	Private	1	Main Gate	Congo Cross	1	3	2	\N	\N	\N	6.0	85.00	\N	Requested	2026-12-07 04:14:33.999321	\N	\N	\N	\N	\N
73	KK-00073	Private	1	Calaba Town	Limkokwing	1	10	1	\N	\N	\N	15.0	105.00	\N	Requested	2026-12-07 08:25:13.949069	\N	\N	\N	\N	\N
74	KK-00074	Private	1	Calaba Town	Limkokwing	1	10	2	6	3	\N	15.0	175.00	\N	Accepted	2026-12-07 08:25:32.441563	2026-12-07 08:25:32.458442	\N	\N	\N	\N
75	KK-00075	Shared	1	Limkokwing	Calaba Town	1	10	1	\N	\N	2026-12-07 17:30:00	15.0	105.00	\N	Requested	2026-12-07 17:14:57.012513	\N	\N	\N	\N	\N
\.


--
-- TOC entry 5393 (class 0 OID 34530)
-- Dependencies: 226
-- Data for Name: routes; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.routes (route_id, campus_id, zone_id, distance_km) FROM stdin;
1	1	1	3.0
2	1	2	5.0
3	1	3	6.0
4	1	4	7.0
5	1	5	8.0
6	1	6	9.0
7	1	7	10.0
8	1	8	12.0
9	1	9	16.0
10	1	10	15.0
11	1	11	18.0
12	1	12	28.0
13	2	1	4.0
14	2	3	7.0
15	2	6	11.0
16	2	5	6.0
17	2	8	9.0
18	2	7	9.0
19	2	11	14.0
20	2	2	6.0
21	3	3	4.0
22	3	6	8.0
23	3	5	6.0
24	3	8	10.0
25	3	7	7.0
26	3	11	16.0
27	4	1	4.0
28	4	3	3.0
29	4	6	6.0
30	4	5	9.0
31	4	7	5.0
32	4	8	13.0
33	5	1	12.0
34	5	3	9.0
35	5	6	5.0
36	5	7	6.0
37	5	9	3.0
38	5	2	8.0
39	6	13	4.0
40	6	14	3.0
41	6	15	5.0
42	7	16	3.0
43	7	17	4.0
44	7	18	5.0
45	8	19	4.0
46	8	20	3.0
47	8	21	5.0
48	1	22	17.0
49	1	23	19.0
50	1	24	6.0
51	1	25	4.0
52	1	26	4.0
53	1	27	7.0
54	1	28	11.0
55	1	29	5.0
56	1	30	9.0
57	1	31	23.0
58	1	32	4.0
59	1	33	20.0
\.


--
-- TOC entry 5423 (class 0 OID 34990)
-- Dependencies: 256
-- Data for Name: sms_outbox; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.sms_outbox (sms_id, user_id, ride_id, message, status, created_at) FROM stdin;
1	22	67	KampusKar KK-00067: Alusine Conteh (077210012, rating 4.67) is coming in Taxi AKT 213 to pick you up at Main Gate. Your fare: SLE 85.00.	Queued	2026-12-05 09:23:17.94656
2	13	\N	KampusKar: your driver account is now APPROVED.	Queued	2026-12-05 09:23:18.003234
3	50	70	KampusKar KK-00070: Ibrahim Kamara (077210011, rating 4.14) is coming in Kekeh KE 4512 to pick you up at Main Gate. Your fare: SLE 105.00.	Queued	2026-12-05 09:54:43.720398
4	53	\N	KampusKar: your driver account is now APPROVED.	Queued	2026-12-06 16:24:40.115897
5	14	\N	KampusKar: your driver account is now APPROVED.	Queued	2026-12-06 16:25:01.931942
6	54	71	KampusKar KK-00071: Fatu Sesay (077230005, rating 0.00) is coming in Kekeh KE 3103 to pick you up at Main Gate. Your fare: SLE 51.00.	Queued	2026-12-06 16:27:18.844087
7	55	74	KampusKar KK-00074: Mohamed Sesay (077210013, rating 4.33) is coming in Taxi AKT 587 to pick you up at Calaba Town. Your fare: SLE 175.00.	Queued	2026-12-07 08:25:32.458442
\.


--
-- TOC entry 5398 (class 0 OID 34589)
-- Dependencies: 231
-- Data for Name: users; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.users (user_id, full_name, phone, email, password_hash, role, campus_id, account_status, created_at) FROM stdin;
1	System Administrator	076100001	admin@kampuskar.sl	7809d465d68bd6fc73a3ba3b75d15474c0d6f683cb97a8520f051dd9cf0d59d2	Admin	1	Active	2026-09-01 09:00:00
2	Mariama Sesay	076100002	mariama.sesay@kampuskar.sl	befeb79d6190582dfa8b07797c546cc7f23ccf59c149cf70caa9ed54ce17178f	Coordinator	1	Active	2026-09-01 09:30:00
3	Daniel Koroma	076100003	daniel.koroma@kampuskar.sl	232f532aba47b4b8c764fdd7828cfc66f758b51efa897d526d94fbd117777b76	Coordinator	2	Active	2026-11-20 10:00:00
4	Ibrahim Kamara	077210011	\N	cc49affa3a7c84b5810e96a0a118f2b41db7181b87a21b616f2fee83fd26acdc	Driver	1	Active	2026-10-05 10:00:00
5	Alusine Conteh	077210012	\N	6c8a06dfddd2dc1eee5438d2a1432e5559404a6ed30c567b0435f393b9992eda	Driver	1	Active	2026-10-05 10:00:00
6	Mohamed Sesay	077210013	\N	3d42189ef759673a981b7bd071dbe9faa3f5feb77d6235533d2f26c80707ceb6	Driver	1	Active	2026-10-05 10:00:00
7	Fatmata Koroma	077210014	\N	43e24c90ee8e7c2a98e3cb2dda5426358c754d601c275147151439dd242d20de	Driver	1	Active	2026-10-05 10:00:00
8	Abu Bakarr Jalloh	077210015	\N	7b4f76a6ddc7b42be6c954767affd1e96b7db364326262772ca0d6b7c0d2ccab	Driver	1	Active	2026-10-05 10:00:00
9	Joseph Turay	077210016	\N	18d6421c85377d737955223d9fab2db5cc38a1ce0704d3626cf8e510bef14449	Driver	1	Active	2026-10-05 10:00:00
10	Samuel Kanu	077210017	\N	e794634cde60d2cb54edbe26fac574c146d4b584ba1e4f91543a5e0bbf270dc0	Driver	1	Active	2026-10-05 10:00:00
11	Hassan Bangura	077210018	\N	d7b755161013b5b7c95f14a163ef87d499054f4cd55fa626438821e434f6571e	Driver	1	Active	2026-10-05 10:00:00
12	Christiana Williams	077210019	\N	b1eb91a018c7b40833b966fd1f58046e8e372129f4831314de2160cd44053967	Driver	1	Active	2026-10-05 10:00:00
15	Coolest Bah	078300101	\N	14a28c8bc353370ed755465cc6b2bc75828e84dc03a999e120b88d612be01c3d	Passenger	1	Active	2026-10-20 12:00:00
16	Aminata Conteh	078300102	\N	c7eb3a30879f1ae5a4166788bcf0064938a4301b34960be100d81d7ed47de8b0	Passenger	1	Active	2026-10-20 12:00:00
17	Fodaywai Kallon	078300103	\N	c70a845cfd1b3b6382067133815814109bcc3395a9bd80711e33008199b37949	Passenger	1	Active	2026-10-20 12:00:00
18	Isatu Jalloh	078300104	\N	620be85ad07d58a27510641a9fc78993e51d24dbe225270d7b80447c87c5d8cd	Passenger	1	Active	2026-10-20 12:00:00
19	Mohamed Koroma	078300105	\N	570f193fc03063c37d1da9be0f1325a6e9dcdaa180eff9385f0e57912babeb7a	Passenger	1	Active	2026-10-20 12:00:00
20	Kadiatu Bangura	078300106	\N	e515367f5eafb792e02277305abe800304a4c58fbac9d4a38829b0ccfd6224d9	Passenger	1	Active	2026-10-20 12:00:00
21	Emmanuel Cole	078300107	\N	c911e23e7613a0aabf081f42686d97bfcd8c9cf75dc44da378f1c179d6dae487	Passenger	1	Active	2026-10-20 12:00:00
22	Hawa Sesay	078300108	\N	d23db2873b5f33456c964388a3667b0ebf6071a8e128a2501c7703f12509d316	Passenger	1	Active	2026-10-20 12:00:00
23	Abdul Rahman Mansaray	078300109	\N	c532145583a2bea90a80cf95cc9fc3f6e5cbbb1a06d047cfe61c76477ccba8d9	Passenger	1	Active	2026-10-20 12:00:00
24	Zainab Turay	078300110	\N	34330a5d7ab416acae6ca611e5d4d4d46f0b1e65063a804e9de8ef0aefa75b1e	Passenger	1	Active	2026-10-20 12:00:00
25	Mr. Sorie Kamara	078300111	\N	7c9171cf6205b1a1259d3d60a88c5c257ffa5852f82dc0ae4e7856e19e8d1502	Passenger	1	Active	2026-10-20 12:00:00
26	Mrs. Josephine Davies	078300112	\N	62b1c98b7c947e0682e71967c94572c88d49f1c2299e2781bde0a265eb5452f9	Passenger	1	Active	2026-10-20 12:00:00
27	Augustine Lebbie	078300113	\N	74e2d1e6667c850220a257d635d987f22e85d0f73df88fab2706cca513d3749b	Passenger	1	Active	2026-10-20 12:00:00
29	Saidu Kamara	077230001	\N	4d2e3f00260205af5080f9a7fce250e7cc64b0e1a86f91b3a385926737676110	Driver	2	Active	2026-11-24 10:00:00
30	Ishmael Conteh	077230002	\N	8c14f370584b28a8a396cb1de5cf74d3bc1e8e8a1e9d7b782d11a48128e400b1	Driver	2	Active	2026-11-24 10:00:00
31	Aminata Turay	077230003	\N	43bab8960de62c949d0707a00c172c20a8a49ef3ee98fb2a3c0fd99bfe73d484	Driver	3	Active	2026-11-24 10:00:00
32	Mohamed Bangura	077230004	\N	0dece01b78b8ecc7e66e58bd9784f9bb5dbd0534de95f4e3207f3e45042e1429	Driver	3	Active	2026-11-24 10:00:00
33	Fatu Sesay	077230005	\N	e0200ae3461ca20722ed9c45aadd8e09d2925f79fbbe8302614643ea03a3cb3a	Driver	4	Active	2026-11-24 10:00:00
34	Abdul Kanu	077230006	\N	266d8b3baed7dfba22b596cfe904d7fc085aebbc37621298d5b507224f38986f	Driver	4	Active	2026-11-24 10:00:00
35	Sheku Koroma	077230007	\N	bfd0ef23b736c6b8b48a9e184bedd369150bf256b16d8a707108cb8ced5cea3d	Driver	5	Active	2026-11-24 10:00:00
36	Mariatu Jalloh	077230008	\N	489bcb5f01cfd20e0eee54875afe6f653c8879383acc77f2fbe65ba4229975d6	Driver	5	Active	2026-11-24 10:00:00
37	Lansana Fofanah	077230009	\N	46164d104b70e6bf98ad596dddc924d29235e086b83ff38e42872bb1f5d7d0be	Driver	6	Active	2026-11-24 10:00:00
38	Brima Sandi	077230010	\N	f80a3e0d46de12e4c5695df6449ed99d77e1f0ae85b952f2c2a42b6d31af6a2f	Driver	6	Active	2026-11-24 10:00:00
39	Kadiatu Kallon	077230011	\N	cff0bdea73c743a34f0b6fecdddda4c81de238ee1473fe55c10466f4e64ac975	Driver	7	Active	2026-11-24 10:00:00
40	Momoh Lahai	077230012	\N	9eae527a68f634687c10cd12e7f846ecad68b93dc6130466a90e13cccc6313b9	Driver	7	Active	2026-11-24 10:00:00
41	Ibrahim Mansaray	077230013	\N	b5d07c4e35145965081eb88cbe1e11f8939922784798b83185c953d99dba8c8e	Driver	8	Active	2026-11-24 10:00:00
42	Haja Kargbo	077230014	\N	f373077ffd89770357c32a6ececeef65599668ccb5c25f91f78b522aa917103d	Driver	8	Active	2026-11-24 10:00:00
43	Mabinty Koroma	078400001	\N	cd2f4d09f3636d17c3ba51183c204f4844dd4fc6b37f371d679722f57349ce80	Passenger	2	Active	2026-11-26 12:00:00
44	Alie Sesay	078400002	\N	a176f69e689d7790f91fce4c3da5b2cfa8ff0d393d0722dcab680b11c1e6c4f5	Passenger	3	Active	2026-11-26 12:00:00
45	Hawa Conteh	078400003	\N	26b5c53dbc2de375570a7bdf461aeada55bdc27992b5de177a4131e4482a0e6a	Passenger	4	Active	2026-11-26 12:00:00
46	Osman Kamara	078400004	\N	181e002f32659f7c74dd101de68892fdb7ccb6dbb8042a2dc033c6ef5151da98	Passenger	5	Active	2026-11-26 12:00:00
47	Sia Lebbie	078400005	\N	01dbd335073c5c33b2fae732e57699d12073a7cd18124f8ce7c2fbdabd8ded94	Passenger	6	Active	2026-11-26 12:00:00
48	Tamba Saffa	078400006	\N	576b78b2dafcc83422e04e71969776e3fd7310bc60a883b62d5f6692cba47038	Passenger	7	Active	2026-11-26 12:00:00
49	Zainab Sankoh	078400007	\N	56ad5b11ddfa5b0cc84318577be021028ca523f958cacc851b83004f30062702	Passenger	8	Active	2026-11-26 12:00:00
28	Fatu Kanneh	078300199	\N	eddeefcfaefaa7d5418bda7384f1ddbe8d7a8a760424d7f9d2603a49fcb8ca9d	Passenger	1	Active	2026-10-20 12:00:00
13	Alpha Kargbo	077210020	\N	b28d2026219452923c3bc7bb8488133e649aa22aff910007f8b0d2766538e2d6	Driver	1	Active	2026-10-05 10:00:00
50	Amadu Borboh Bah	074699982	\N	5e645f66598f40132b4d4aad47f2379bc4cdffeca4def2cf44ac4258343e9dad	Passenger	1	Active	2026-12-05 09:54:43.679953
51	Zainab Bah	074567892	\N	4f0749d5d681dc219b6bb45dc059bc348ba8433da570687ed8481fd7ca6b816b	Passenger	1	Active	2026-12-05 09:56:56.052884
52	Princess Turay	074201323	\N	f4085efe1d6f351187e10d8013c3626fa0caccda3990bcb20cafcffef12fef01	Passenger	1	Active	2026-12-05 10:51:11.724343
53	Santigie Momoh	099876543	\N	b861670655324c3e2b0973689260f6af77a81b3aa098c2e884a9fcb6b42c1195	Driver	1	Active	2026-12-06 16:21:32.64063
14	Musa Fofanah	077210021	\N	3c5ad8fce59e0ab4f5b52ae6b2e318b297d2c9d3d12bf17e7dcf3daad5539bcb	Driver	1	Active	2026-10-05 10:00:00
54	Albertmans	099123456	\N	ec84713239c660ce43c237db3ae37f2643051f9a7d3788e0de5672d726ffaf5b	Passenger	4	Active	2026-12-06 16:26:42.198941
55	Mohamed Alpha Dumbuya	074123456	\N	424744543659221ef9bd3bc97abffba18f990ff9875e26820516251372f25c09	Passenger	1	Active	2026-12-07 08:25:13.922137
\.


--
-- TOC entry 5417 (class 0 OID 34914)
-- Dependencies: 250
-- Data for Name: vehicle_expenses; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.vehicle_expenses (expense_id, vehicle_id, expense_date, category, amount, notes) FROM stdin;
1	6	2026-11-02	Fuel	423.00	Weekly fuel
2	6	2026-11-09	Fuel	452.00	Weekly fuel
3	6	2026-11-16	Fuel	441.00	Weekly fuel
4	6	2026-11-23	Fuel	448.00	Weekly fuel
5	6	2026-11-30	Fuel	401.00	Weekly fuel
6	6	2026-11-30	Driver Pay	2500.00	November salary
7	6	2026-11-14	Maintenance	300.00	Oil change and service
8	7	2026-11-02	Fuel	182.00	Weekly fuel
9	7	2026-11-09	Fuel	176.00	Weekly fuel
10	7	2026-11-16	Fuel	167.00	Weekly fuel
11	7	2026-11-23	Fuel	173.00	Weekly fuel
12	7	2026-11-30	Fuel	173.00	Weekly fuel
13	7	2026-11-30	Driver Pay	1800.00	November salary
14	7	2026-11-14	Maintenance	150.00	Oil change and service
15	8	2026-11-02	Fuel	421.00	Weekly fuel
16	8	2026-11-09	Fuel	450.00	Weekly fuel
17	8	2026-11-16	Fuel	431.00	Weekly fuel
18	8	2026-11-23	Fuel	450.00	Weekly fuel
19	8	2026-11-30	Fuel	447.00	Weekly fuel
20	8	2026-11-30	Driver Pay	2500.00	November salary
21	8	2026-11-14	Maintenance	150.00	Oil change and service
22	8	2026-11-03	Insurance	350.00	Monthly insurance
23	9	2026-11-02	Fuel	499.00	Weekly fuel
24	9	2026-11-09	Fuel	516.00	Weekly fuel
25	9	2026-11-16	Fuel	553.00	Weekly fuel
26	9	2026-11-23	Fuel	514.00	Weekly fuel
27	9	2026-11-30	Fuel	501.00	Weekly fuel
28	9	2026-11-30	Driver Pay	2700.00	November salary
29	9	2026-11-14	Maintenance	220.00	Oil change and service
30	9	2026-11-03	Insurance	420.00	Monthly insurance
31	8	2026-11-21	Repairs	640.00	Brake pads replaced
\.


--
-- TOC entry 5402 (class 0 OID 34667)
-- Dependencies: 235
-- Data for Name: vehicle_owners; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.vehicle_owners (owner_id, full_name, phone, agreement_ref, agreement_date) FROM stdin;
1	Alhaji Mansaray	076450001	KK-PA-2026-001	2026-09-15
2	Hawa Bangura	076450002	KK-PA-2026-002	2026-09-22
3	Patrick Cole	076450003	KK-PA-2026-003	2026-11-25
\.


--
-- TOC entry 5395 (class 0 OID 34554)
-- Dependencies: 228
-- Data for Name: vehicle_types; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.vehicle_types (type_id, type_name, base_fare, per_km_rate, minimum_fare, max_passengers) FROM stdin;
1	Kekeh	15.00	6.00	20.00	3
2	Taxi	25.00	10.00	35.00	4
3	Private Car	40.00	14.00	50.00	4
\.


--
-- TOC entry 5404 (class 0 OID 34684)
-- Dependencies: 237
-- Data for Name: vehicles; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.vehicles (vehicle_id, registration_no, type_id, make_model, colour, supply_model, owner_id, roadworthy_expiry, insurance_expiry, approval_status) FROM stdin;
1	KE 4512	1	Bajaj RE	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
2	AKT 213	2	Toyota Corolla	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
3	AKT 587	2	Nissan Sunny	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
4	APC 940	3	Toyota RAV4	Silver	Independent	\N	2027-06-30	2027-03-31	Approved
5	KE 7730	1	TVS King	Green	Independent	\N	2027-06-30	2027-03-31	Approved
6	AKT 330	2	Toyota Corolla	Yellow	Partnership	1	2027-06-30	2027-03-31	Approved
7	KE 6108	1	Bajaj RE	Yellow	Partnership	2	2027-06-30	2027-03-31	Approved
8	KKC 001	2	Toyota Corolla	White	Company	\N	2027-06-30	2027-03-31	Approved
9	KKC 002	3	Hyundai Elantra	White	Company	\N	2027-06-30	2027-03-31	Approved
10	KE 9921	1	Bajaj RE	Blue	Independent	\N	2027-06-30	2027-03-31	Pending
12	AKT 812	2	Nissan Almera	Yellow	Partnership	3	2027-06-30	2027-03-31	Pending
13	KE 3101	1	Bajaj RE	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
14	AKT 9101	2	Toyota Corolla	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
15	KE 3102	1	TVS King	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
16	AKT 9102	2	Toyota Corolla	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
17	KE 3103	1	Bajaj RE	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
18	AKT 9103	2	Nissan Sunny	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
19	KE 3104	1	TVS King	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
20	AKT 9104	2	Toyota Corolla	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
21	KE 3105	1	Bajaj RE	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
22	AKT 9105	2	Toyota Corolla	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
23	KE 3106	1	TVS King	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
24	AKT 9106	2	Nissan Sunny	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
25	KE 3107	1	Bajaj RE	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
26	AKT 9107	2	Toyota Corolla	Yellow	Independent	\N	2027-06-30	2027-03-31	Approved
11	AKT 765	2	Toyota Corolla	Yellow	Independent	\N	2027-06-30	2027-12-31	Approved
\.


--
-- TOC entry 5391 (class 0 OID 34518)
-- Dependencies: 224
-- Data for Name: zones; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zones (zone_id, zone_name, city) FROM stdin;
1	Tower Hill	Freetown
2	Murray Town	Freetown
3	Congo Cross	Freetown
4	Hill Station	Freetown
5	Kissy	Freetown
6	Lumley	Freetown
7	Aberdeen	Freetown
8	Wellington	Freetown
9	Goderich	Freetown
10	Calaba Town	Freetown
11	Jui	Freetown
12	Waterloo	Western Area Rural
13	Bo Town Centre	Bo
14	Bo Lorry Park	Bo
15	Bo Government Hospital	Bo
16	Kenema Town Centre	Kenema
17	Kenema Lorry Park	Kenema
18	Kenema Government Hospital	Kenema
19	Makeni Town Centre	Makeni
20	Makeni Lorry Park	Makeni
21	Makeni Government Hospital	Makeni
22	Allen Town	Freetown
23	Hamilton	Freetown
24	Dwazark	Freetown
25	Brookfields	Freetown
26	Kingtom	Freetown
27	Wilberforce	Freetown
28	Juba	Freetown
29	Kingharman Road	Freetown
30	Regent	Freetown
31	Grafton	Freetown
32	Mountain Cut	Freetown
33	Kossoh Town	Freetown
\.


--
-- TOC entry 5451 (class 0 OID 0)
-- Dependencies: 257
-- Name: audit_log_log_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.audit_log_log_id_seq', 12, true);


--
-- TOC entry 5452 (class 0 OID 0)
-- Dependencies: 219
-- Name: campuses_campus_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.campuses_campus_id_seq', 8, true);


--
-- TOC entry 5453 (class 0 OID 0)
-- Dependencies: 247
-- Name: commission_settlements_settlement_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.commission_settlements_settlement_id_seq', 25, true);


--
-- TOC entry 5454 (class 0 OID 0)
-- Dependencies: 253
-- Name: complaints_complaint_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.complaints_complaint_id_seq', 8, true);


--
-- TOC entry 5455 (class 0 OID 0)
-- Dependencies: 238
-- Name: driver_assignments_assignment_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.driver_assignments_assignment_id_seq', 29, true);


--
-- TOC entry 5456 (class 0 OID 0)
-- Dependencies: 244
-- Name: payments_payment_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.payments_payment_id_seq', 75, true);


--
-- TOC entry 5457 (class 0 OID 0)
-- Dependencies: 221
-- Name: pickup_points_point_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.pickup_points_point_id_seq', 9, true);


--
-- TOC entry 5458 (class 0 OID 0)
-- Dependencies: 259
-- Name: places_place_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.places_place_id_seq', 1, true);


--
-- TOC entry 5459 (class 0 OID 0)
-- Dependencies: 251
-- Name: ratings_rating_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.ratings_rating_id_seq', 54, true);


--
-- TOC entry 5460 (class 0 OID 0)
-- Dependencies: 240
-- Name: ride_code_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.ride_code_seq', 75, true);


--
-- TOC entry 5461 (class 0 OID 0)
-- Dependencies: 241
-- Name: rides_ride_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.rides_ride_id_seq', 75, true);


--
-- TOC entry 5462 (class 0 OID 0)
-- Dependencies: 225
-- Name: routes_route_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.routes_route_id_seq', 59, true);


--
-- TOC entry 5463 (class 0 OID 0)
-- Dependencies: 255
-- Name: sms_outbox_sms_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.sms_outbox_sms_id_seq', 7, true);


--
-- TOC entry 5464 (class 0 OID 0)
-- Dependencies: 230
-- Name: users_user_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.users_user_id_seq', 55, true);


--
-- TOC entry 5465 (class 0 OID 0)
-- Dependencies: 249
-- Name: vehicle_expenses_expense_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.vehicle_expenses_expense_id_seq', 31, true);


--
-- TOC entry 5466 (class 0 OID 0)
-- Dependencies: 234
-- Name: vehicle_owners_owner_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.vehicle_owners_owner_id_seq', 3, true);


--
-- TOC entry 5467 (class 0 OID 0)
-- Dependencies: 227
-- Name: vehicle_types_type_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.vehicle_types_type_id_seq', 3, true);


--
-- TOC entry 5468 (class 0 OID 0)
-- Dependencies: 236
-- Name: vehicles_vehicle_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.vehicles_vehicle_id_seq', 26, true);


--
-- TOC entry 5469 (class 0 OID 0)
-- Dependencies: 223
-- Name: zones_zone_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zones_zone_id_seq', 33, true);


--
-- TOC entry 5180 (class 2606 OID 35028)
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (log_id);


--
-- TOC entry 5093 (class 2606 OID 34495)
-- Name: campuses campuses_campus_code_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.campuses
    ADD CONSTRAINT campuses_campus_code_key UNIQUE (campus_code);


--
-- TOC entry 5095 (class 2606 OID 34497)
-- Name: campuses campuses_campus_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.campuses
    ADD CONSTRAINT campuses_campus_name_key UNIQUE (campus_name);


--
-- TOC entry 5097 (class 2606 OID 34493)
-- Name: campuses campuses_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.campuses
    ADD CONSTRAINT campuses_pkey PRIMARY KEY (campus_id);


--
-- TOC entry 5163 (class 2606 OID 34907)
-- Name: commission_settlements commission_settlements_driver_id_week_start_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.commission_settlements
    ADD CONSTRAINT commission_settlements_driver_id_week_start_key UNIQUE (driver_id, week_start);


--
-- TOC entry 5165 (class 2606 OID 34905)
-- Name: commission_settlements commission_settlements_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.commission_settlements
    ADD CONSTRAINT commission_settlements_pkey PRIMARY KEY (settlement_id);


--
-- TOC entry 5174 (class 2606 OID 34973)
-- Name: complaints complaints_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.complaints
    ADD CONSTRAINT complaints_pkey PRIMARY KEY (complaint_id);


--
-- TOC entry 5142 (class 2606 OID 34730)
-- Name: driver_assignments driver_assignments_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.driver_assignments
    ADD CONSTRAINT driver_assignments_pkey PRIMARY KEY (assignment_id);


--
-- TOC entry 5127 (class 2606 OID 34655)
-- Name: drivers drivers_licence_no_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_licence_no_key UNIQUE (licence_no);


--
-- TOC entry 5129 (class 2606 OID 34653)
-- Name: drivers drivers_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_pkey PRIMARY KEY (driver_id);


--
-- TOC entry 5123 (class 2606 OID 34624)
-- Name: passengers passengers_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.passengers
    ADD CONSTRAINT passengers_pkey PRIMARY KEY (passenger_id);


--
-- TOC entry 5125 (class 2606 OID 34626)
-- Name: passengers passengers_university_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.passengers
    ADD CONSTRAINT passengers_university_id_key UNIQUE (university_id);


--
-- TOC entry 5157 (class 2606 OID 34847)
-- Name: payments payments_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_pkey PRIMARY KEY (payment_id);


--
-- TOC entry 5159 (class 2606 OID 34849)
-- Name: payments payments_ride_id_passenger_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_ride_id_passenger_id_key UNIQUE (ride_id, passenger_id);


--
-- TOC entry 5099 (class 2606 OID 34511)
-- Name: pickup_points pickup_points_campus_id_point_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.pickup_points
    ADD CONSTRAINT pickup_points_campus_id_point_name_key UNIQUE (campus_id, point_name);


--
-- TOC entry 5101 (class 2606 OID 34509)
-- Name: pickup_points pickup_points_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.pickup_points
    ADD CONSTRAINT pickup_points_pkey PRIMARY KEY (point_id);


--
-- TOC entry 5182 (class 2606 OID 35047)
-- Name: places places_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.places
    ADD CONSTRAINT places_pkey PRIMARY KEY (place_id);


--
-- TOC entry 5184 (class 2606 OID 35049)
-- Name: places places_place_key_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.places
    ADD CONSTRAINT places_place_key_key UNIQUE (place_key);


--
-- TOC entry 5170 (class 2606 OID 34946)
-- Name: ratings ratings_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ratings
    ADD CONSTRAINT ratings_pkey PRIMARY KEY (rating_id);


--
-- TOC entry 5172 (class 2606 OID 34948)
-- Name: ratings ratings_ride_id_passenger_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ratings
    ADD CONSTRAINT ratings_ride_id_passenger_id_key UNIQUE (ride_id, passenger_id);


--
-- TOC entry 5115 (class 2606 OID 34587)
-- Name: revenue_models revenue_models_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.revenue_models
    ADD CONSTRAINT revenue_models_pkey PRIMARY KEY (model_name);


--
-- TOC entry 5161 (class 2606 OID 34872)
-- Name: ride_earnings ride_earnings_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ride_earnings
    ADD CONSTRAINT ride_earnings_pkey PRIMARY KEY (ride_id);


--
-- TOC entry 5155 (class 2606 OID 34821)
-- Name: ride_passengers ride_passengers_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ride_passengers
    ADD CONSTRAINT ride_passengers_pkey PRIMARY KEY (ride_id, passenger_id);


--
-- TOC entry 5150 (class 2606 OID 34774)
-- Name: rides rides_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides
    ADD CONSTRAINT rides_pkey PRIMARY KEY (ride_id);


--
-- TOC entry 5152 (class 2606 OID 34776)
-- Name: rides rides_ride_code_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides
    ADD CONSTRAINT rides_ride_code_key UNIQUE (ride_code);


--
-- TOC entry 5107 (class 2606 OID 34542)
-- Name: routes routes_campus_id_zone_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.routes
    ADD CONSTRAINT routes_campus_id_zone_id_key UNIQUE (campus_id, zone_id);


--
-- TOC entry 5109 (class 2606 OID 34540)
-- Name: routes routes_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.routes
    ADD CONSTRAINT routes_pkey PRIMARY KEY (route_id);


--
-- TOC entry 5178 (class 2606 OID 35003)
-- Name: sms_outbox sms_outbox_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sms_outbox
    ADD CONSTRAINT sms_outbox_pkey PRIMARY KEY (sms_id);


--
-- TOC entry 5117 (class 2606 OID 34611)
-- Name: users users_email_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_email_key UNIQUE (email);


--
-- TOC entry 5119 (class 2606 OID 34609)
-- Name: users users_phone_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_phone_key UNIQUE (phone);


--
-- TOC entry 5121 (class 2606 OID 34607)
-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (user_id);


--
-- TOC entry 5168 (class 2606 OID 34927)
-- Name: vehicle_expenses vehicle_expenses_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_expenses
    ADD CONSTRAINT vehicle_expenses_pkey PRIMARY KEY (expense_id);


--
-- TOC entry 5132 (class 2606 OID 34682)
-- Name: vehicle_owners vehicle_owners_agreement_ref_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_owners
    ADD CONSTRAINT vehicle_owners_agreement_ref_key UNIQUE (agreement_ref);


--
-- TOC entry 5134 (class 2606 OID 34680)
-- Name: vehicle_owners vehicle_owners_phone_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_owners
    ADD CONSTRAINT vehicle_owners_phone_key UNIQUE (phone);


--
-- TOC entry 5136 (class 2606 OID 34678)
-- Name: vehicle_owners vehicle_owners_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_owners
    ADD CONSTRAINT vehicle_owners_pkey PRIMARY KEY (owner_id);


--
-- TOC entry 5111 (class 2606 OID 34570)
-- Name: vehicle_types vehicle_types_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_types
    ADD CONSTRAINT vehicle_types_pkey PRIMARY KEY (type_id);


--
-- TOC entry 5113 (class 2606 OID 34572)
-- Name: vehicle_types vehicle_types_type_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_types
    ADD CONSTRAINT vehicle_types_type_name_key UNIQUE (type_name);


--
-- TOC entry 5138 (class 2606 OID 34701)
-- Name: vehicles vehicles_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_pkey PRIMARY KEY (vehicle_id);


--
-- TOC entry 5140 (class 2606 OID 34703)
-- Name: vehicles vehicles_registration_no_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_registration_no_key UNIQUE (registration_no);


--
-- TOC entry 5103 (class 2606 OID 34526)
-- Name: zones zones_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zones
    ADD CONSTRAINT zones_pkey PRIMARY KEY (zone_id);


--
-- TOC entry 5105 (class 2606 OID 34528)
-- Name: zones zones_zone_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zones
    ADD CONSTRAINT zones_zone_name_key UNIQUE (zone_name);


--
-- TOC entry 5175 (class 1259 OID 35112)
-- Name: idx_complaints_status; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_complaints_status ON public.complaints USING btree (status);


--
-- TOC entry 5130 (class 1259 OID 35114)
-- Name: idx_drivers_online; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_drivers_online ON public.drivers USING btree (rating_avg DESC) WHERE (is_online AND ((approval_status)::text = 'Approved'::text));


--
-- TOC entry 5166 (class 1259 OID 35113)
-- Name: idx_expenses_vehicle_date; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_expenses_vehicle_date ON public.vehicle_expenses USING btree (vehicle_id, expense_date);


--
-- TOC entry 5153 (class 1259 OID 35111)
-- Name: idx_ride_passengers_pass; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_ride_passengers_pass ON public.ride_passengers USING btree (passenger_id);


--
-- TOC entry 5145 (class 1259 OID 35108)
-- Name: idx_rides_driver; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_rides_driver ON public.rides USING btree (driver_id, status);


--
-- TOC entry 5146 (class 1259 OID 35109)
-- Name: idx_rides_requested_at; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_rides_requested_at ON public.rides USING btree (requested_at DESC);


--
-- TOC entry 5147 (class 1259 OID 35110)
-- Name: idx_rides_shared_departure; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_rides_shared_departure ON public.rides USING btree (campus_id, type_id, scheduled_for) WHERE ((ride_type)::text = 'Shared'::text);


--
-- TOC entry 5148 (class 1259 OID 35107)
-- Name: idx_rides_status; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_rides_status ON public.rides USING btree (status);


--
-- TOC entry 5176 (class 1259 OID 35115)
-- Name: idx_sms_status; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_sms_status ON public.sms_outbox USING btree (status);


--
-- TOC entry 5143 (class 1259 OID 35116)
-- Name: ux_assignment_active_driver; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX ux_assignment_active_driver ON public.driver_assignments USING btree (driver_id) WHERE (end_date IS NULL);


--
-- TOC entry 5144 (class 1259 OID 35117)
-- Name: ux_assignment_active_vehicle; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX ux_assignment_active_vehicle ON public.driver_assignments USING btree (vehicle_id) WHERE (end_date IS NULL);


--
-- TOC entry 5230 (class 2620 OID 35062)
-- Name: complaints trg_complaint_safety; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_complaint_safety BEFORE INSERT ON public.complaints FOR EACH ROW EXECUTE FUNCTION public.trg_fn_complaint_safety();


--
-- TOC entry 5216 (class 2620 OID 35063)
-- Name: drivers trg_driver_approval; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_driver_approval BEFORE UPDATE OF approval_status ON public.drivers FOR EACH ROW EXECUTE FUNCTION public.trg_fn_driver_approval();


--
-- TOC entry 5217 (class 2620 OID 35064)
-- Name: drivers trg_driver_online; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_driver_online BEFORE UPDATE OF is_online ON public.drivers FOR EACH ROW EXECUTE FUNCTION public.trg_fn_driver_online();


--
-- TOC entry 5227 (class 2620 OID 35066)
-- Name: payments trg_payment_check; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_payment_check BEFORE INSERT ON public.payments FOR EACH ROW EXECUTE FUNCTION public.trg_fn_payment_check();


--
-- TOC entry 5228 (class 2620 OID 35061)
-- Name: ratings trg_rating_average; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_rating_average AFTER INSERT OR DELETE OR UPDATE ON public.ratings FOR EACH ROW EXECUTE FUNCTION public.trg_fn_rating_average();


--
-- TOC entry 5229 (class 2620 OID 35060)
-- Name: ratings trg_rating_check; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_rating_check BEFORE INSERT ON public.ratings FOR EACH ROW EXECUTE FUNCTION public.trg_fn_rating_check();


--
-- TOC entry 5219 (class 2620 OID 35057)
-- Name: rides trg_ride_audit; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_ride_audit AFTER UPDATE OF status ON public.rides FOR EACH ROW WHEN (((old.status)::text IS DISTINCT FROM (new.status)::text)) EXECUTE FUNCTION public.trg_fn_ride_audit();


--
-- TOC entry 5225 (class 2620 OID 35058)
-- Name: ride_passengers trg_ride_capacity; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_ride_capacity BEFORE INSERT OR UPDATE OF seats ON public.ride_passengers FOR EACH ROW EXECUTE FUNCTION public.trg_fn_ride_capacity();


--
-- TOC entry 5220 (class 2620 OID 35054)
-- Name: rides trg_ride_driver_check; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_ride_driver_check BEFORE INSERT OR UPDATE OF driver_id, vehicle_id ON public.rides FOR EACH ROW EXECUTE FUNCTION public.trg_fn_ride_driver_check();


--
-- TOC entry 5221 (class 2620 OID 35055)
-- Name: rides trg_ride_earnings; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_ride_earnings AFTER UPDATE OF status ON public.rides FOR EACH ROW WHEN ((((new.status)::text = 'Completed'::text) AND ((old.status)::text <> 'Completed'::text))) EXECUTE FUNCTION public.trg_fn_ride_earnings();


--
-- TOC entry 5222 (class 2620 OID 35052)
-- Name: rides trg_ride_prepare; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_ride_prepare BEFORE INSERT ON public.rides FOR EACH ROW EXECUTE FUNCTION public.trg_fn_ride_prepare();


--
-- TOC entry 5226 (class 2620 OID 35059)
-- Name: ride_passengers trg_ride_shares; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_ride_shares AFTER INSERT OR DELETE OR UPDATE OF seats ON public.ride_passengers FOR EACH ROW EXECUTE FUNCTION public.trg_fn_ride_shares();


--
-- TOC entry 5223 (class 2620 OID 35056)
-- Name: rides trg_ride_sms; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_ride_sms AFTER UPDATE OF status ON public.rides FOR EACH ROW WHEN (((old.status)::text IS DISTINCT FROM (new.status)::text)) EXECUTE FUNCTION public.trg_fn_ride_sms();


--
-- TOC entry 5224 (class 2620 OID 35053)
-- Name: rides trg_ride_status_flow; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_ride_status_flow BEFORE UPDATE OF status ON public.rides FOR EACH ROW EXECUTE FUNCTION public.trg_fn_ride_status_flow();


--
-- TOC entry 5218 (class 2620 OID 35065)
-- Name: vehicles trg_vehicle_documents; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_vehicle_documents BEFORE INSERT OR UPDATE ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.trg_fn_vehicle_documents();


--
-- TOC entry 5208 (class 2606 OID 34908)
-- Name: commission_settlements commission_settlements_driver_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.commission_settlements
    ADD CONSTRAINT commission_settlements_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(driver_id);


--
-- TOC entry 5211 (class 2606 OID 34984)
-- Name: complaints complaints_handled_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.complaints
    ADD CONSTRAINT complaints_handled_by_fkey FOREIGN KEY (handled_by) REFERENCES public.users(user_id);


--
-- TOC entry 5212 (class 2606 OID 34979)
-- Name: complaints complaints_passenger_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.complaints
    ADD CONSTRAINT complaints_passenger_id_fkey FOREIGN KEY (passenger_id) REFERENCES public.passengers(passenger_id);


--
-- TOC entry 5213 (class 2606 OID 34974)
-- Name: complaints complaints_ride_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.complaints
    ADD CONSTRAINT complaints_ride_id_fkey FOREIGN KEY (ride_id) REFERENCES public.rides(ride_id) ON DELETE SET NULL;


--
-- TOC entry 5195 (class 2606 OID 34731)
-- Name: driver_assignments driver_assignments_driver_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.driver_assignments
    ADD CONSTRAINT driver_assignments_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(driver_id) ON DELETE CASCADE;


--
-- TOC entry 5196 (class 2606 OID 34736)
-- Name: driver_assignments driver_assignments_vehicle_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.driver_assignments
    ADD CONSTRAINT driver_assignments_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(vehicle_id) ON DELETE CASCADE;


--
-- TOC entry 5190 (class 2606 OID 34661)
-- Name: drivers drivers_approved_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.users(user_id);


--
-- TOC entry 5191 (class 2606 OID 34656)
-- Name: drivers drivers_driver_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.users(user_id) ON DELETE CASCADE;


--
-- TOC entry 5189 (class 2606 OID 34627)
-- Name: passengers passengers_passenger_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.passengers
    ADD CONSTRAINT passengers_passenger_id_fkey FOREIGN KEY (passenger_id) REFERENCES public.users(user_id) ON DELETE CASCADE;


--
-- TOC entry 5205 (class 2606 OID 34850)
-- Name: payments payments_ride_id_passenger_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_ride_id_passenger_id_fkey FOREIGN KEY (ride_id, passenger_id) REFERENCES public.ride_passengers(ride_id, passenger_id) ON DELETE CASCADE;


--
-- TOC entry 5185 (class 2606 OID 34512)
-- Name: pickup_points pickup_points_campus_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.pickup_points
    ADD CONSTRAINT pickup_points_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(campus_id) ON DELETE CASCADE;


--
-- TOC entry 5210 (class 2606 OID 34949)
-- Name: ratings ratings_ride_id_passenger_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ratings
    ADD CONSTRAINT ratings_ride_id_passenger_id_fkey FOREIGN KEY (ride_id, passenger_id) REFERENCES public.ride_passengers(ride_id, passenger_id) ON DELETE CASCADE;


--
-- TOC entry 5206 (class 2606 OID 34878)
-- Name: ride_earnings ride_earnings_model_name_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ride_earnings
    ADD CONSTRAINT ride_earnings_model_name_fkey FOREIGN KEY (model_name) REFERENCES public.revenue_models(model_name);


--
-- TOC entry 5207 (class 2606 OID 34873)
-- Name: ride_earnings ride_earnings_ride_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ride_earnings
    ADD CONSTRAINT ride_earnings_ride_id_fkey FOREIGN KEY (ride_id) REFERENCES public.rides(ride_id) ON DELETE CASCADE;


--
-- TOC entry 5203 (class 2606 OID 34827)
-- Name: ride_passengers ride_passengers_passenger_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ride_passengers
    ADD CONSTRAINT ride_passengers_passenger_id_fkey FOREIGN KEY (passenger_id) REFERENCES public.passengers(passenger_id);


--
-- TOC entry 5204 (class 2606 OID 34822)
-- Name: ride_passengers ride_passengers_ride_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ride_passengers
    ADD CONSTRAINT ride_passengers_ride_id_fkey FOREIGN KEY (ride_id) REFERENCES public.rides(ride_id) ON DELETE CASCADE;


--
-- TOC entry 5197 (class 2606 OID 34777)
-- Name: rides rides_campus_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides
    ADD CONSTRAINT rides_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(campus_id);


--
-- TOC entry 5198 (class 2606 OID 34797)
-- Name: rides rides_driver_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides
    ADD CONSTRAINT rides_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(driver_id);


--
-- TOC entry 5199 (class 2606 OID 34782)
-- Name: rides rides_pickup_point_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides
    ADD CONSTRAINT rides_pickup_point_id_fkey FOREIGN KEY (pickup_point_id) REFERENCES public.pickup_points(point_id);


--
-- TOC entry 5200 (class 2606 OID 34787)
-- Name: rides rides_route_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides
    ADD CONSTRAINT rides_route_id_fkey FOREIGN KEY (route_id) REFERENCES public.routes(route_id);


--
-- TOC entry 5201 (class 2606 OID 34792)
-- Name: rides rides_type_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides
    ADD CONSTRAINT rides_type_id_fkey FOREIGN KEY (type_id) REFERENCES public.vehicle_types(type_id);


--
-- TOC entry 5202 (class 2606 OID 34802)
-- Name: rides rides_vehicle_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rides
    ADD CONSTRAINT rides_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(vehicle_id);


--
-- TOC entry 5186 (class 2606 OID 34543)
-- Name: routes routes_campus_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.routes
    ADD CONSTRAINT routes_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(campus_id) ON DELETE CASCADE;


--
-- TOC entry 5187 (class 2606 OID 34548)
-- Name: routes routes_zone_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.routes
    ADD CONSTRAINT routes_zone_id_fkey FOREIGN KEY (zone_id) REFERENCES public.zones(zone_id);


--
-- TOC entry 5214 (class 2606 OID 35009)
-- Name: sms_outbox sms_outbox_ride_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sms_outbox
    ADD CONSTRAINT sms_outbox_ride_id_fkey FOREIGN KEY (ride_id) REFERENCES public.rides(ride_id) ON DELETE SET NULL;


--
-- TOC entry 5215 (class 2606 OID 35004)
-- Name: sms_outbox sms_outbox_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sms_outbox
    ADD CONSTRAINT sms_outbox_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(user_id) ON DELETE CASCADE;


--
-- TOC entry 5188 (class 2606 OID 34612)
-- Name: users users_campus_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(campus_id);


--
-- TOC entry 5209 (class 2606 OID 34928)
-- Name: vehicle_expenses vehicle_expenses_vehicle_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicle_expenses
    ADD CONSTRAINT vehicle_expenses_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(vehicle_id) ON DELETE CASCADE;


--
-- TOC entry 5192 (class 2606 OID 34714)
-- Name: vehicles vehicles_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.vehicle_owners(owner_id);


--
-- TOC entry 5193 (class 2606 OID 34709)
-- Name: vehicles vehicles_supply_model_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_supply_model_fkey FOREIGN KEY (supply_model) REFERENCES public.revenue_models(model_name);


--
-- TOC entry 5194 (class 2606 OID 34704)
-- Name: vehicles vehicles_type_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_type_id_fkey FOREIGN KEY (type_id) REFERENCES public.vehicle_types(type_id);


-- Completed on 2026-12-08 02:38:42

--
-- PostgreSQL database dump complete
--

\unrestrict cNQwADAUKV14n7w81luAwkyZdZs5eboWPaE0bq1ecAG0DTKixw09rl5EjhlfmKn

