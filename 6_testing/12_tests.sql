/* =====================================================================
   PART 12 - TESTING QUERIES
   Each test shows that a constraint, trigger, view, function or
   procedure works. Expected results are written beside each test.
   ===================================================================== */

-- TEST 1: procedure 10.1 + trigger 7.1 - a private taxi request gets its fare from the rates
--         (Main Gate to Congo Cross, 6 km: 25 + 10 x 6 = SLE 85.00)
CALL sp_request_ride(22, 'LUCT', 'Main Gate', 'Congo Cross', 'Taxi', 'Private', NULL, 1, NULL, NULL);
SELECT ride_code, ride_type, distance_km, estimated_fare, status FROM rides ORDER BY ride_id DESC LIMIT 1;

-- TEST 2: procedure 10.2 + triggers 7.3, 7.5, 7.6 - the best available taxi driver is matched,
--         the passenger gets an SMS with the driver and vehicle details, and the change is audited.
--         (PostgreSQL does not allow a subquery inside CALL, so the ride number is written out:
--          ride 67 is the ride created in TEST 1.)
CALL sp_match_driver(67, NULL);
SELECT ride_code, status, driver_name, driver_phone, driver_rating, registration_no, wait_minutes
FROM v_ride_details WHERE ride_id = (SELECT MAX(ride_id) FROM rides);
SELECT message FROM sms_outbox ORDER BY sms_id DESC LIMIT 1;

-- TEST 3: procedure 10.3 + triggers 7.2, 7.4 - start and complete the ride; the fare is divided
--         (independent driver: SLE 80.75 to the driver, SLE 4.25 commission to KampusKar)
CALL sp_update_ride_status(67, 'In Progress');
CALL sp_update_ride_status(67, 'Completed');
SELECT * FROM ride_earnings WHERE ride_id = (SELECT MAX(ride_id) FROM rides);

-- TEST 4: triggers 7.9 + 7.10 - the passenger rates the ride and the driver's average changes
INSERT INTO ratings (ride_id, passenger_id, stars, comment)
VALUES ((SELECT MAX(ride_id) FROM rides), 22, 5, 'Quick pickup at the main gate');
SELECT u.full_name, d.rating_avg, d.rating_count
FROM drivers d JOIN users u ON d.driver_id = u.user_id
WHERE d.driver_id = (SELECT driver_id FROM rides WHERE ride_id = (SELECT MAX(ride_id) FROM rides));

-- TEST 5: trigger 7.15 - the passenger pays the exact fare share
INSERT INTO payments (ride_id, passenger_id, amount, method)
VALUES ((SELECT MAX(ride_id) FROM rides), 22, 85.00, 'Orange Money');

-- TEST 6: trigger 7.11 + procedure 10.8 - a safety complaint takes the driver offline at once;
--         the coordinator dismisses it after checking, and the driver can go online again
INSERT INTO complaints (ride_id, passenger_id, category, description)
VALUES ((SELECT MAX(ride_id) FROM rides), 22, 'Safety', 'Driver did not stop fully at the junction.');
SELECT c.status, d.is_online FROM complaints c JOIN rides r ON c.ride_id = r.ride_id
JOIN drivers d ON r.driver_id = d.driver_id ORDER BY c.complaint_id DESC LIMIT 1;    -- Investigating, false
CALL sp_resolve_complaint(8, 2, 'Dismissed',
                          'Dash camera checked: the driver stopped correctly.');
UPDATE drivers SET is_online = TRUE
WHERE driver_id = (SELECT driver_id FROM rides WHERE ride_id = (SELECT MAX(ride_id) FROM rides));

-- TEST 7: procedure 10.4 + trigger 7.12 - the pending driver is approved (audit row and SMS)
CALL sp_decide_driver(13, 1, 'Approved');
SELECT approval_status, approved_at IS NOT NULL AS stamped FROM drivers WHERE driver_id = 13;
SELECT action, old_value, new_value FROM audit_log ORDER BY log_id DESC LIMIT 1;

-- TEST 8: views and functions
SELECT * FROM v_departure_board ORDER BY scheduled_for;
SELECT full_name, type_name, registration_no, rating_avg FROM v_available_drivers ORDER BY rating_avg DESC;
SELECT full_name, completed_rides, rating_avg, complaints, commission_owed FROM v_driver_performance ORDER BY completed_rides DESC;
SELECT * FROM v_commission_owed ORDER BY balance_owed DESC;
SELECT * FROM v_vehicle_monthly_profit ORDER BY registration_no, month;
SELECT * FROM v_revenue_by_model ORDER BY month, model_name;
SELECT * FROM v_pending_approvals;
SELECT * FROM fn_campus_kpis('LUCT', '2026-11-01', '2026-11-30');
SELECT * FROM fn_driver_earnings(5, '2026-11-01', '2026-11-30');
SELECT fn_estimate_fare(1, 6) AS kekeh_6km, fn_estimate_fare(2, 6) AS taxi_6km, fn_estimate_fare(3, 6) AS car_6km;

-- TEST 9: procedure 10.1 + functions 6.2, 6.3 + trigger 7.1 - typed places.
--         (a) A student at home in Calaba Town books a kekeh TO Limkokwing: the saved route is
--             found in the other direction (15 km, 15 + 6 x 15 = SLE 105.00).
--         (b) A student goes from the Car Park to her house, which is not a saved destination,
--             so she types the distance (4.5 km by taxi: 25 + 10 x 4.5 = SLE 70.00).
CALL sp_request_ride(17, 'LUCT', 'Calaba Town', 'Limkokwing', 'Kekeh', 'Private', NULL, 1, NULL, NULL);
CALL sp_request_ride(21, 'LUCT', 'Car Park', 'Hill Cot Road, house 12', 'Taxi', 'Private', NULL, 1, 4.5, NULL);
SELECT ride_code, pickup, destination, distance_km, vehicle_type, estimated_fare, route_id IS NOT NULL AS saved_route
FROM v_ride_details ORDER BY ride_id DESC LIMIT 2;

-- The tests below are EXPECTED TO FAIL with an error message. They are commented
-- out so that the script runs from top to bottom; run each one on its own.

-- TEST 10: trigger 7.2 - a completed ride cannot go back to Requested
-- UPDATE rides SET status = 'Requested' WHERE ride_code = 'KK-00001';

-- TEST 11: trigger 7.3 - a suspended driver cannot be given a ride
-- UPDATE rides SET driver_id = 14, vehicle_id = 11 WHERE ride_id = (SELECT MIN(ride_id) FROM rides WHERE status = 'Requested');

-- TEST 12: trigger 7.7 - a kekeh carries at most 3 passengers: ride KK-00061 (shared kekeh to Lumley)
--          already has 1 passenger, so 3 more seats are refused
-- INSERT INTO ride_passengers (ride_id, passenger_id, seats) VALUES (61, 15, 3);

-- TEST 13: trigger 7.13 - a suspended driver cannot go online
-- UPDATE drivers SET is_online = TRUE WHERE driver_id = 14;

-- TEST 14: CHECK constraint - a partnership vehicle must have an owner
-- INSERT INTO vehicles (registration_no, type_id, make_model, colour, supply_model, roadworthy_expiry, insurance_expiry) VALUES ('AKT 999', 2, 'Toyota Corolla', 'Yellow', 'Partnership', '2027-06-30', '2027-06-30');

-- TEST 15: trigger 7.15 - a payment must match the passenger's fare share
-- INSERT INTO payments (ride_id, passenger_id, amount, method) SELECT rp.ride_id, rp.passenger_id, 1.00, 'Cash' FROM ride_passengers rp JOIN rides r ON rp.ride_id = r.ride_id LEFT JOIN payments p ON p.ride_id = rp.ride_id AND p.passenger_id = rp.passenger_id WHERE r.status = 'Completed' AND p.payment_id IS NULL LIMIT 1;

-- TEST 16: CHECK constraint - phone numbers must be 9 digits starting with 0
-- INSERT INTO users (full_name, phone, password_hash, role) VALUES ('Test User', '12345', REPEAT('a', 64), 'Passenger');

-- TEST 17: procedure 10.7 - a weekly commission cannot be under-paid
-- CALL sp_settle_commission(4, 1.00, 'Orange Money', 'OM-TEST');      -- settlement 4 is pending (SLE 11.40 due)

-- TEST 18: trigger 7.1 - a typed place that is not a saved route needs a distance
-- CALL sp_request_ride(21, 'LUCT', 'Main Gate', 'Hill Cot Road', 'Taxi', 'Private', NULL, 1, NULL, NULL);

-- TEST 19: CHECK constraint - a map position must be inside Sierra Leone (this one is in London)
-- INSERT INTO places (place_key, display_name, latitude, longitude) VALUES ('london', 'London, United Kingdom', 51.507, -0.128);

/* ============================ END OF SCRIPT ============================ */
