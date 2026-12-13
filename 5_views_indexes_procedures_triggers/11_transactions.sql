/* =====================================================================
   PART 11 - TRANSACTIONS
   ===================================================================== */

-- 11.1 COMMIT: three students book the same shared taxi to Congo Cross after
--      afternoon classes. The three bookings are saved together or not at all.
--      (The next class day: Monday if today is Saturday, because there are no Sunday departures.)
--      (6 km by taxi = SLE 85, so each passenger pays SLE 28.33.)
BEGIN;
    CALL sp_request_ride(18, 'LUCT', 'Main Gate', 'Congo Cross', 'Taxi', 'Shared', (CURRENT_DATE + CASE WHEN EXTRACT(ISODOW FROM CURRENT_DATE) = 6 THEN 2 ELSE 1 END) + TIME '14:30', 1, NULL, NULL);
    CALL sp_request_ride(19, 'LUCT', 'Main Gate', 'Congo Cross', 'Taxi', 'Shared', (CURRENT_DATE + CASE WHEN EXTRACT(ISODOW FROM CURRENT_DATE) = 6 THEN 2 ELSE 1 END) + TIME '14:35', 1, NULL, NULL);
    CALL sp_request_ride(20, 'LUCT', 'main gate', 'congo cross', 'Taxi', 'Shared', (CURRENT_DATE + CASE WHEN EXTRACT(ISODOW FROM CURRENT_DATE) = 6 THEN 2 ELSE 1 END) + TIME '14:25', 1, NULL, NULL);
COMMIT;
SELECT ride_code, destination, vehicle_type, total_fare, seats_booked, share_now
FROM v_departure_board WHERE destination = 'Congo Cross';

-- 11.2 ROLLBACK: a wrong fare rate is typed and undone, so no fare changes.
BEGIN;
    UPDATE vehicle_types SET per_km_rate = 100 WHERE type_name = 'Taxi';     -- mistake: should be 10
    SELECT fn_estimate_fare(2, 6) AS wrong_taxi_fare_for_6_km;              -- SLE 625 inside the transaction
ROLLBACK;
SELECT fn_estimate_fare(2, 6) AS taxi_fare_for_6_km;                        -- back to SLE 85

-- 11.3 SAVEPOINT: keep the first change, undo only the second one.
BEGIN;
    UPDATE pickup_points SET description = 'Main entrance; drivers queue on the left'
    WHERE point_name = 'Main Gate' AND campus_id = (SELECT campus_id FROM campuses WHERE campus_code = 'LUCT');
    SAVEPOINT after_description;
    UPDATE vehicle_types SET minimum_fare = 0 WHERE type_name = 'Kekeh';    -- wrong value
    ROLLBACK TO SAVEPOINT after_description;
COMMIT;
SELECT c.campus_code, p.point_name, p.description FROM pickup_points p JOIN campuses c ON p.campus_id = c.campus_id
WHERE c.campus_code = 'LUCT' AND p.point_name = 'Main Gate';
SELECT type_name, minimum_fare FROM vehicle_types WHERE type_name = 'Kekeh';
