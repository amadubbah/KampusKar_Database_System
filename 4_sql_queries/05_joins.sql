/* =====================================================================
   PART 5 - JOIN QUERIES
   ===================================================================== */

-- 5.1 INNER JOIN (8 tables): completed rides with campus, places, passenger, driver, rating, vehicle and fare
SELECT r.ride_code, r.completed_at::DATE AS ride_date, c.campus_code, r.pickup_location AS pickup,
       r.dropoff_location AS destination, p.full_name AS passenger, du.full_name AS driver, d.rating_avg,
       vt.type_name, v.registration_no, rp.fare_share AS passenger_paid
FROM rides r
INNER JOIN campuses c         ON r.campus_id = c.campus_id
INNER JOIN ride_passengers rp ON r.ride_id = rp.ride_id
INNER JOIN users p            ON rp.passenger_id = p.user_id
INNER JOIN users du           ON r.driver_id = du.user_id
INNER JOIN drivers d          ON r.driver_id = d.driver_id
INNER JOIN vehicles v         ON r.vehicle_id = v.vehicle_id
INNER JOIN vehicle_types vt   ON v.type_id = vt.type_id
WHERE r.status = 'Completed'
ORDER BY r.completed_at DESC
LIMIT 15;

-- 5.2 LEFT JOIN: every vehicle with its current driver (a new partnership taxi has none yet)
SELECT v.registration_no, vt.type_name, v.supply_model, v.approval_status,
       COALESCE(u.full_name, 'No driver assigned') AS current_driver
FROM vehicles v
JOIN vehicle_types vt ON v.type_id = vt.type_id
LEFT JOIN driver_assignments da ON v.vehicle_id = da.vehicle_id AND da.end_date IS NULL
LEFT JOIN users u ON da.driver_id = u.user_id
ORDER BY v.supply_model, v.registration_no;

-- 5.3 LEFT JOIN + GROUP BY: rides from every pickup point (gates of campuses with no rides yet show 0)
SELECT c.campus_code, pp.point_name, pp.is_standby, COUNT(r.ride_id) AS rides
FROM pickup_points pp
JOIN campuses c ON pp.campus_id = c.campus_id
LEFT JOIN rides r ON r.pickup_point_id = pp.point_id
GROUP BY c.campus_code, pp.point_name, pp.is_standby
ORDER BY rides DESC;

-- 5.4 RIGHT JOIN: every vehicle type with completed rides and fares collected
SELECT vt.type_name, COUNT(r.ride_id) AS completed_rides, COALESCE(SUM(r.final_fare), 0) AS fares_sle
FROM rides r
JOIN vehicles v ON r.vehicle_id = v.vehicle_id AND r.status = 'Completed'
RIGHT JOIN vehicle_types vt ON v.type_id = vt.type_id
GROUP BY vt.type_name
ORDER BY fares_sle DESC;

-- 5.5 JOIN + GROUP BY + HAVING: drivers whose average rating is below 3.5
SELECT u.full_name AS driver, d.approval_status, ROUND(AVG(rt.stars), 2) AS average_stars, COUNT(*) AS ratings
FROM ratings rt
JOIN rides r   ON rt.ride_id = r.ride_id
JOIN drivers d ON r.driver_id = d.driver_id
JOIN users u   ON d.driver_id = u.user_id
GROUP BY u.full_name, d.approval_status
HAVING AVG(rt.stars) < 3.5;

-- 5.6 JOIN + GROUP BY: how fares were divided under each vehicle-supply model
SELECT m.model_name, m.driver_pct || '/' || m.owner_pct || '/' || m.company_pct AS driver_owner_company_pct,
       COUNT(e.ride_id) AS rides, SUM(e.gross_fare) AS gross_fare, SUM(e.driver_amount) AS to_drivers,
       SUM(e.owner_amount) AS to_owners, SUM(e.company_amount) AS to_kampuskar
FROM revenue_models m
LEFT JOIN ride_earnings e ON m.model_name = e.model_name
GROUP BY m.model_name, m.driver_pct, m.owner_pct, m.company_pct
ORDER BY rides DESC;

-- 5.7 JOIN + GROUP BY: shared rides, how many people shared them and what each paid
SELECT r.ride_code, r.scheduled_for, r.dropoff_location AS destination, vt.type_name, r.final_fare,
       COUNT(rp.passenger_id) AS passengers, MIN(rp.fare_share) AS each_paid,
       STRING_AGG(u.full_name, ', ' ORDER BY u.full_name) AS shared_by
FROM rides r
JOIN ride_passengers rp ON r.ride_id = rp.ride_id
JOIN users u            ON rp.passenger_id = u.user_id
JOIN vehicle_types vt   ON r.type_id = vt.type_id
WHERE r.ride_type = 'Shared' AND r.status = 'Completed'
GROUP BY r.ride_code, r.scheduled_for, r.dropoff_location, vt.type_name, r.final_fare
ORDER BY r.scheduled_for;

-- 5.8 LEFT JOINs: complaints with the passenger, the ride's driver and the coordinator handling it
SELECT cp.complaint_id, cp.category, cp.status, pu.full_name AS passenger, r.ride_code,
       COALESCE(du.full_name, '-') AS driver, COALESCE(hu.full_name, 'Not assigned') AS handled_by
FROM complaints cp
JOIN users pu      ON cp.passenger_id = pu.user_id
LEFT JOIN rides r  ON cp.ride_id = r.ride_id
LEFT JOIN users du ON r.driver_id = du.user_id
LEFT JOIN users hu ON cp.handled_by = hu.user_id
ORDER BY cp.created_at;

-- 5.9 Joining the users table twice: each driver and the administrator who approved them
SELECT du.full_name AS driver, d.employment_type, d.approval_status, au.full_name AS approved_by,
       d.approved_at::DATE AS approved_on
FROM drivers d
JOIN users du      ON d.driver_id = du.user_id
LEFT JOIN users au ON d.approved_by = au.user_id
ORDER BY du.full_name;
