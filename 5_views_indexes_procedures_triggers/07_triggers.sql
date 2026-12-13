/* =====================================================================
   PART 7 - TRIGGERS
   Each trigger has a trigger function (what to do) and a trigger
   (when to do it).
   ===================================================================== */

-- 7.1 TRIGGER: prepare a new ride before it is saved.
--     Fires BEFORE INSERT on rides. The passenger types the pickup and drop-off
--     places. If the trip is a saved route of the campus (for example
--     'Main Gate' to 'Calaba Town', or 'Calaba Town' to 'Limkokwing') the trigger
--     links the route and pickup point and copies the distance; otherwise the
--     distance must be given. It also checks that the pickup point and route
--     belong to the ride's campus, that a shared ride has a departure time,
--     and calculates the estimated fare with fn_estimate_fare.
CREATE OR REPLACE FUNCTION trg_fn_ride_prepare()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ride_prepare
BEFORE INSERT ON rides
FOR EACH ROW
EXECUTE FUNCTION trg_fn_ride_prepare();


-- 7.2 TRIGGER: control the ride status flow and record when each stage happened.
--     Fires BEFORE UPDATE OF status on rides. Allowed changes:
--       Requested -> Accepted or Cancelled
--       Accepted  -> In Progress or Cancelled
--       In Progress -> Completed
--     Completing a ride fixes the final fare (the estimate, unless a fare was entered).
CREATE OR REPLACE FUNCTION trg_fn_ride_status_flow()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ride_status_flow
BEFORE UPDATE OF status ON rides
FOR EACH ROW
EXECUTE FUNCTION trg_fn_ride_status_flow();


-- 7.3 TRIGGER: only an approved driver with an approved, insured vehicle of the
--     requested type can be given a ride ("a driver will not receive bookings
--     until the account and vehicle have been approved").
--     Fires BEFORE INSERT, or BEFORE UPDATE of driver_id / vehicle_id, on rides.
CREATE OR REPLACE FUNCTION trg_fn_ride_driver_check()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ride_driver_check
BEFORE INSERT OR UPDATE OF driver_id, vehicle_id ON rides
FOR EACH ROW
EXECUTE FUNCTION trg_fn_ride_driver_check();


-- 7.4 TRIGGER: when a ride is completed, divide the fare under the vehicle's
--     supply model (Independent 95/5, Partnership 25 owner / 75 KampusKar,
--     Company 100 KampusKar) and fix each passenger's final share.
--     Fires AFTER UPDATE OF status on rides, only when the ride becomes Completed.
CREATE OR REPLACE FUNCTION trg_fn_ride_earnings()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ride_earnings
AFTER UPDATE OF status ON rides
FOR EACH ROW
WHEN (NEW.status = 'Completed' AND OLD.status <> 'Completed')
EXECUTE FUNCTION trg_fn_ride_earnings();


-- 7.5 TRIGGER: send an SMS confirmation to every passenger when a driver accepts
--     the ride or the ride is cancelled (for passengers without mobile data).
--     Fires AFTER UPDATE OF status on rides.
CREATE OR REPLACE FUNCTION trg_fn_ride_sms()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ride_sms
AFTER UPDATE OF status ON rides
FOR EACH ROW
WHEN (OLD.status IS DISTINCT FROM NEW.status)
EXECUTE FUNCTION trg_fn_ride_sms();


-- 7.6 TRIGGER: write every ride status change into the audit log.
CREATE OR REPLACE FUNCTION trg_fn_ride_audit()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO audit_log (table_name, record_id, action, old_value, new_value)
    VALUES ('rides', NEW.ride_id, 'RIDE STATUS', NEW.ride_code || ': ' || OLD.status, NEW.ride_code || ': ' || NEW.status);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ride_audit
AFTER UPDATE OF status ON rides
FOR EACH ROW
WHEN (OLD.status IS DISTINCT FROM NEW.status)
EXECUTE FUNCTION trg_fn_ride_audit();


-- 7.7 TRIGGER: check seats before a passenger is added to a ride.
--     A private ride has one booking; a shared ride cannot carry more people
--     than the vehicle's safe seating limit; nobody can join a ride that has started.
--     Fires BEFORE INSERT or UPDATE OF seats on ride_passengers.
CREATE OR REPLACE FUNCTION trg_fn_ride_capacity()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ride_capacity
BEFORE INSERT OR UPDATE OF seats ON ride_passengers
FOR EACH ROW
EXECUTE FUNCTION trg_fn_ride_capacity();


-- 7.8 TRIGGER: divide the fare again whenever passengers join, leave or change seats
--     (for example SLE 85 shared by three people = SLE 28.33 each).
--     Fires AFTER INSERT, DELETE or UPDATE OF seats on ride_passengers.
CREATE OR REPLACE FUNCTION trg_fn_ride_shares()
RETURNS TRIGGER AS $$
BEGIN
    PERFORM fn_recalculate_shares(COALESCE(NEW.ride_id, OLD.ride_id));
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_ride_shares
AFTER INSERT OR DELETE OR UPDATE OF seats ON ride_passengers
FOR EACH ROW
EXECUTE FUNCTION trg_fn_ride_shares();


-- 7.9 TRIGGER: a passenger may only rate a ride that has been completed.
--     Fires BEFORE INSERT on ratings.
CREATE OR REPLACE FUNCTION trg_fn_rating_check()
RETURNS TRIGGER AS $$
BEGIN
    IF (SELECT status FROM rides WHERE ride_id = NEW.ride_id) <> 'Completed' THEN
        RAISE EXCEPTION 'Only a completed ride can be rated.';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_rating_check
BEFORE INSERT ON ratings
FOR EACH ROW
EXECUTE FUNCTION trg_fn_rating_check();


-- 7.10 TRIGGER: keep each driver's average rating and rating count up to date.
--      Fires AFTER INSERT, UPDATE or DELETE on ratings.
CREATE OR REPLACE FUNCTION trg_fn_rating_average()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_rating_average
AFTER INSERT OR UPDATE OR DELETE ON ratings
FOR EACH ROW
EXECUTE FUNCTION trg_fn_rating_average();


-- 7.11 TRIGGER: a safety complaint is investigated at once and the driver is
--      taken offline until a coordinator reviews it (report section 8).
--      Fires BEFORE INSERT on complaints.
CREATE OR REPLACE FUNCTION trg_fn_complaint_safety()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_complaint_safety
BEFORE INSERT ON complaints
FOR EACH ROW
EXECUTE FUNCTION trg_fn_complaint_safety();


-- 7.12 TRIGGER: when an administrator changes a driver's approval status,
--      stamp the approval time, take rejected or suspended drivers offline,
--      record the change in the audit log and send the driver an SMS.
--      Fires BEFORE UPDATE OF approval_status on drivers.
CREATE OR REPLACE FUNCTION trg_fn_driver_approval()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_driver_approval
BEFORE UPDATE OF approval_status ON drivers
FOR EACH ROW
EXECUTE FUNCTION trg_fn_driver_approval();


-- 7.13 TRIGGER: only an approved driver can go online to receive bookings.
--      Fires BEFORE UPDATE OF is_online on drivers.
CREATE OR REPLACE FUNCTION trg_fn_driver_online()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.is_online AND NEW.approval_status <> 'Approved' THEN
        RAISE EXCEPTION 'Only an approved driver can go online.';
    END IF;
    IF NEW.is_online AND NEW.licence_expiry < CURRENT_DATE THEN
        RAISE EXCEPTION 'The driving licence has expired.';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_driver_online
BEFORE UPDATE OF is_online ON drivers
FOR EACH ROW
EXECUTE FUNCTION trg_fn_driver_online();


-- 7.14 TRIGGER: a vehicle can only be approved if its roadworthiness and
--      insurance certificates are still valid (report section 8).
--      Fires BEFORE INSERT or UPDATE on vehicles.
CREATE OR REPLACE FUNCTION trg_fn_vehicle_documents()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.approval_status = 'Approved'
       AND (NEW.roadworthy_expiry < CURRENT_DATE OR NEW.insurance_expiry < CURRENT_DATE) THEN
        RAISE EXCEPTION 'Vehicle % cannot be approved: roadworthiness or insurance has expired.', NEW.registration_no;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_vehicle_documents
BEFORE INSERT OR UPDATE ON vehicles
FOR EACH ROW
EXECUTE FUNCTION trg_fn_vehicle_documents();


-- 7.15 TRIGGER: a payment must be for a completed ride and match the passenger's share.
--      Fires BEFORE INSERT on payments.
CREATE OR REPLACE FUNCTION trg_fn_payment_check()
RETURNS TRIGGER AS $$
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
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_payment_check
BEFORE INSERT ON payments
FOR EACH ROW
EXECUTE FUNCTION trg_fn_payment_check();
