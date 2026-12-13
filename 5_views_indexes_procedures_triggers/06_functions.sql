/* =====================================================================
   PART 6 - FUNCTIONS
   ===================================================================== */

-- 6.1 Estimated fare: base fare + rate per km x distance, never below the minimum fare
CREATE OR REPLACE FUNCTION fn_estimate_fare(p_type_id INT, p_distance_km NUMERIC)
RETURNS NUMERIC AS $$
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
$$ LANGUAGE plpgsql;

-- 6.2 Tidy a typed place name so that 'calaba  town' and 'Calaba Town' are the same place
CREATE OR REPLACE FUNCTION fn_place_key(p_place VARCHAR)
RETURNS VARCHAR AS $$
BEGIN
    RETURN LOWER(REGEXP_REPLACE(TRIM(p_place), '\s+', ' ', 'g'));
END;
$$ LANGUAGE plpgsql IMMUTABLE;

-- 6.3 Find the saved route between two typed places, in either direction.
--     One end must be the campus (a pickup point name such as 'Main Gate' or 'Car Park',
--     the campus code such as 'LUCT', or part of its name such as 'Limkokwing'), and the
--     other end a destination saved for that campus (such as 'Calaba Town').
--     Returns no row when the trip is not a saved route; the distance must then be typed.
CREATE OR REPLACE FUNCTION fn_find_route(p_campus_id INT, p_from VARCHAR, p_to VARCHAR)
RETURNS TABLE (route_id INT, point_id INT, distance_km NUMERIC) AS $$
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
$$ LANGUAGE plpgsql;

-- 6.4 Which class-departure period a time belongs to
CREATE OR REPLACE FUNCTION fn_departure_slot(p_time TIMESTAMP)
RETURNS VARCHAR AS $$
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
$$ LANGUAGE plpgsql IMMUTABLE;

-- 6.5 Seats already booked on a ride
CREATE OR REPLACE FUNCTION fn_seats_booked(p_ride_id INT)
RETURNS INT AS $$
BEGIN
    RETURN COALESCE((SELECT SUM(seats) FROM ride_passengers WHERE ride_id = p_ride_id), 0);
END;
$$ LANGUAGE plpgsql;

-- 6.6 Divide a ride's fare between its passengers by the seats each booked
CREATE OR REPLACE FUNCTION fn_recalculate_shares(p_ride_id INT)
RETURNS VOID AS $$
BEGIN
    UPDATE ride_passengers rp
    SET fare_share = ROUND(COALESCE(r.final_fare, r.estimated_fare) * rp.seats / fn_seats_booked(p_ride_id), 2)
    FROM rides r
    WHERE rp.ride_id = p_ride_id
      AND r.ride_id = p_ride_id;
END;
$$ LANGUAGE plpgsql;

-- 6.7 A driver's earnings between two dates (returns one row)
CREATE OR REPLACE FUNCTION fn_driver_earnings(p_driver_id INT, p_from DATE, p_to DATE)
RETURNS TABLE (rides BIGINT, gross_fare NUMERIC, driver_amount NUMERIC, commission NUMERIC) AS $$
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
$$ LANGUAGE plpgsql;

-- 6.8 Pilot evaluation figures for a campus over a period (report section 8)
CREATE OR REPLACE FUNCTION fn_campus_kpis(p_campus_code VARCHAR, p_from DATE, p_to DATE)
RETURNS TABLE (requests BIGINT, completed BIGINT, completion_pct NUMERIC, avg_wait_minutes NUMERIC,
               shared_pct NUMERIC, avg_rating NUMERIC, complaints BIGINT, fares_sle NUMERIC) AS $$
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
$$ LANGUAGE plpgsql;
