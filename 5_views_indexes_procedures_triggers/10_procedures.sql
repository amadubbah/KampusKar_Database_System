/* =====================================================================
   PART 10 - STORED PROCEDURES
   ===================================================================== */

-- 10.1 A passenger requests a ride.
--      The pickup and drop-off places are typed freely, for example
--      'Main Gate' -> 'Congo Cross', 'Calaba Town' -> 'Limkokwing', or
--      'Car Park' -> 'Hill Cot Road, house 12'. The campus says which campus's
--      drivers serve the ride. For a saved route the distance is found
--      automatically; for any other place p_distance_km must be given.
--      For a shared ride, the passenger joins an open shared ride with the same
--      pickup, drop-off and vehicle type within 15 minutes of the requested time,
--      if it still has seats. Otherwise a new ride is created.
--      The ride id is returned in p_ride_id.
DROP PROCEDURE IF EXISTS sp_request_ride(INT, INT, VARCHAR, VARCHAR, VARCHAR, TIMESTAMP, INT, INT);   -- older version
CREATE OR REPLACE PROCEDURE sp_request_ride(
    p_passenger_id  INT,
    p_campus_code   VARCHAR,
    p_pickup        VARCHAR,
    p_dropoff       VARCHAR,
    p_vehicle_type  VARCHAR,
    p_ride_type     VARCHAR,
    p_scheduled_for TIMESTAMP DEFAULT NULL,
    p_seats         INT DEFAULT 1,
    p_distance_km   NUMERIC DEFAULT NULL,
    INOUT p_ride_id INT DEFAULT NULL
)
LANGUAGE plpgsql AS $$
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

-- 10.2 Match a requested ride with the best available driver:
--      approved, online, not busy, on the same campus, with an approved vehicle of
--      the requested type; the highest-rated driver is chosen first.
CREATE OR REPLACE PROCEDURE sp_match_driver(p_ride_id INT, INOUT p_driver_id INT DEFAULT NULL)
LANGUAGE plpgsql AS $$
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

-- 10.3 Move a ride to its next stage (start, complete or cancel)
CREATE OR REPLACE PROCEDURE sp_update_ride_status(p_ride_id INT, p_status VARCHAR, p_reason VARCHAR DEFAULT NULL)
LANGUAGE plpgsql AS $$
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

-- 10.4 Approve, reject or suspend a driver (administrator only)
CREATE OR REPLACE PROCEDURE sp_decide_driver(p_driver_id INT, p_admin_id INT, p_decision VARCHAR)
LANGUAGE plpgsql AS $$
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

-- 10.5 Approve or reject a vehicle after checking its documents
CREATE OR REPLACE PROCEDURE sp_decide_vehicle(p_vehicle_id INT, p_decision VARCHAR)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE vehicles SET approval_status = p_decision WHERE vehicle_id = p_vehicle_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vehicle % does not exist.', p_vehicle_id;
    END IF;
    INSERT INTO audit_log (table_name, record_id, action, new_value)
    VALUES ('vehicles', p_vehicle_id, 'VEHICLE APPROVAL', p_decision);
END;
$$;

-- 10.6 Create (or refresh) the weekly commission bills of independent drivers
CREATE OR REPLACE PROCEDURE sp_generate_weekly_settlements(p_week_start DATE)
LANGUAGE plpgsql AS $$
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

-- 10.7 Record a driver's weekly commission payment (mobile money)
CREATE OR REPLACE PROCEDURE sp_settle_commission(p_settlement_id INT, p_amount NUMERIC, p_method VARCHAR, p_reference VARCHAR)
LANGUAGE plpgsql AS $$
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

-- 10.8 Close a complaint. Upholding a safety complaint suspends the driver;
--      dismissing it lets the driver go back online.
CREATE OR REPLACE PROCEDURE sp_resolve_complaint(p_complaint_id INT, p_handler_id INT, p_status VARCHAR,
                                                 p_resolution VARCHAR, p_suspend_driver BOOLEAN DEFAULT FALSE)
LANGUAGE plpgsql AS $$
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
