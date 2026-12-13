/* =====================================================================
   SQL QUERIES USED BY THE KAMPUSKAR APPLICATION (PROG211 OOP 1)
   ---------------------------------------------------------------------
   Every SQL statement the Python application sends to kampuskar_db,
   copied from kampuskar-app/database/repositories.py and grouped by the
   repository class and method that runs it.

   The app never pastes user input into SQL. psycopg2 sends each value
   separately (%s in the Python code), which stops SQL injection. Here the
   same queries are written as PostgreSQL PREPARE statements, where $1, $2
   ... stand for those values. Running this file checks that every query
   the app uses is valid against the database; nothing is changed.

   Run it after kampuskar_db.sql (pgAdmin Query Tool: open the file, F5;
   or psql -U postgres -d kampuskar_db -f 4_sql_queries/app_queries.sql).
   To see one of them working, remove the DEALLOCATE ALL line at the end,
   run the file, then for example:
       EXECUTE riderepository_for_passenger(16);    -- My trips of passenger 16
       EXECUTE riderepository_departure_board;      -- the Departures page
   ===================================================================== */


-- =====================================================================
-- UserRepository
-- =====================================================================

-- UserRepository.fetch_all()
PREPARE userrepository_fetch_all AS
SELECT u.*, c.campus_code FROM users u LEFT JOIN campuses c ON u.campus_id = c.campus_id ORDER BY u.user_id;

-- UserRepository.authenticate()
PREPARE userrepository_authenticate AS
SELECT u.user_id, u.full_name, u.phone, u.role, u.account_status, c.campus_code,
    p.category, p.university_id,
    d.licence_no, d.licence_expiry, d.employment_type, d.approval_status, d.is_online,
    d.rating_avg, d.rating_count
    FROM users u
    LEFT JOIN campuses c   ON u.campus_id = c.campus_id
    LEFT JOIN passengers p ON u.user_id = p.passenger_id
    LEFT JOIN drivers d    ON u.user_id = d.driver_id
    WHERE u.phone = $1 AND u.password_hash = $2;

-- UserRepository.passengers()
PREPARE userrepository_passengers AS
SELECT u.user_id, u.full_name, u.phone, u.email, p.university_id, p.category, c.campus_code,
    u.account_status, u.created_at::DATE AS joined,
    COUNT(rp.ride_id) FILTER (WHERE r.status = 'Completed') AS trips,
    COALESCE(SUM(rp.fare_share) FILTER (WHERE r.status = 'Completed'), 0) AS spent
    FROM passengers p
    JOIN users u ON p.passenger_id = u.user_id
    LEFT JOIN campuses c ON u.campus_id = c.campus_id
    LEFT JOIN ride_passengers rp ON rp.passenger_id = p.passenger_id
    LEFT JOIN rides r ON rp.ride_id = r.ride_id
    GROUP BY u.user_id, p.university_id, p.category, c.campus_code
    ORDER BY u.full_name;

-- UserRepository.register_passenger(): Two INSERTs in ONE transaction: the users row and the passengers row.
PREPARE userrepository_register_passenger_1 AS
INSERT INTO users (full_name, phone, email, password_hash, role, campus_id)
    VALUES ($1, $2, $3, $4, 'Passenger', (SELECT campus_id FROM campuses WHERE campus_code = $5))
    RETURNING user_id;
PREPARE userrepository_register_passenger_2 AS
INSERT INTO passengers (passenger_id, university_id, category) VALUES ($1, $2, $3);

-- UserRepository.find_passenger()
PREPARE userrepository_find_passenger AS
SELECT u.user_id, u.full_name, u.phone, u.account_status FROM users u
    JOIN passengers p ON p.passenger_id = u.user_id WHERE u.phone = $1;

-- UserRepository.update_passenger()
PREPARE userrepository_update_passenger_1 AS
UPDATE users SET full_name = $1, phone = $2, email = $3 WHERE user_id = $4;
PREPARE userrepository_update_passenger_2 AS
UPDATE passengers SET category = $1, university_id = $2 WHERE passenger_id = $3;

-- UserRepository.set_account_status()
PREPARE userrepository_set_account_status AS
UPDATE users SET account_status = $1 WHERE user_id = $2;

-- UserRepository.change_password()
PREPARE userrepository_change_password AS
UPDATE users SET password_hash = $1 WHERE user_id = $2;

-- =====================================================================
-- DriverRepository
-- =====================================================================

-- DriverRepository.fetch_all()
PREPARE driverrepository_fetch_all AS
SELECT p.*, d.licence_no, d.licence_expiry, u.email, c.campus_code, au.full_name AS approved_by_name
    FROM v_driver_performance p
    JOIN drivers d ON p.driver_id = d.driver_id
    JOIN users u   ON d.driver_id = u.user_id
    LEFT JOIN campuses c ON u.campus_id = c.campus_id
    LEFT JOIN users au   ON d.approved_by = au.user_id
    ORDER BY p.approval_status = 'Approved' DESC, p.full_name;

-- DriverRepository.fetch_one()
PREPARE driverrepository_fetch_one AS
SELECT p.*, d.licence_no, d.licence_expiry, u.email, da.vehicle_id
    FROM v_driver_performance p
    JOIN drivers d ON p.driver_id = d.driver_id
    JOIN users u   ON d.driver_id = u.user_id
    LEFT JOIN driver_assignments da ON da.driver_id = d.driver_id AND da.end_date IS NULL
    WHERE p.driver_id = $1;

-- DriverRepository.register(): A new driver always starts as Pending: an administrator must approve them.
PREPARE driverrepository_register_1 AS
INSERT INTO users (full_name, phone, email, password_hash, role, campus_id)
    VALUES ($1, $2, $3, $4, 'Driver', (SELECT campus_id FROM campuses WHERE campus_code = $5))
    RETURNING user_id;
PREPARE driverrepository_register_2 AS
INSERT INTO drivers (driver_id, licence_no, licence_expiry, employment_type)
    VALUES ($1, $2, $3, $4);

-- DriverRepository.update()
PREPARE driverrepository_update_1 AS
UPDATE users SET full_name = $1, phone = $2, email = $3 WHERE user_id = $4;
PREPARE driverrepository_update_2 AS
UPDATE drivers SET licence_no = $1, licence_expiry = $2, employment_type = $3
    WHERE driver_id = $4;

-- DriverRepository.decide(): Approve, reject or suspend (stored procedure sp_decide_driver).
-- The app runs this stored procedure (values filled in by the app):
-- CALL sp_decide_driver($1, $2, $3);

-- DriverRepository.set_online()
PREPARE driverrepository_set_online AS
UPDATE drivers SET is_online = $1 WHERE driver_id = $2;

-- DriverRepository.assign_vehicle(): End the current assignments of this driver and vehicle, then start the new one.
PREPARE driverrepository_assign_vehicle_1 AS
UPDATE driver_assignments SET end_date = CURRENT_DATE
    WHERE end_date IS NULL AND (driver_id = $1 OR vehicle_id = $2);
PREPARE driverrepository_assign_vehicle_2 AS
INSERT INTO driver_assignments (driver_id, vehicle_id, start_date) VALUES ($1, $2, CURRENT_DATE);

-- DriverRepository.earnings()
PREPARE driverrepository_earnings AS
SELECT * FROM fn_driver_earnings($1, $2, $3);

-- DriverRepository.weekly_earnings()
PREPARE driverrepository_weekly_earnings AS
SELECT DATE_TRUNC('week', r.completed_at)::DATE AS week, COUNT(*) AS rides,
    SUM(e.gross_fare) AS fares, SUM(e.driver_amount) AS earned,
    SUM(e.company_amount) FILTER (WHERE e.model_name = 'Independent') AS commission
    FROM ride_earnings e JOIN rides r ON e.ride_id = r.ride_id
    WHERE r.driver_id = $1 GROUP BY 1 ORDER BY 1 DESC;

-- =====================================================================
-- VehicleRepository
-- =====================================================================

-- VehicleRepository.fetch_all()
PREPARE vehiclerepository_fetch_all AS
SELECT v.*, vt.type_name, vt.max_passengers, o.full_name AS owner_name, o.agreement_ref,
    u.full_name AS driver_name, da.driver_id,
    (SELECT COUNT(*) FROM rides r WHERE r.vehicle_id = v.vehicle_id AND r.status = 'Completed') AS rides
    FROM vehicles v
    JOIN vehicle_types vt ON v.type_id = vt.type_id
    LEFT JOIN vehicle_owners o ON v.owner_id = o.owner_id
    LEFT JOIN driver_assignments da ON da.vehicle_id = v.vehicle_id AND da.end_date IS NULL
    LEFT JOIN users u ON da.driver_id = u.user_id
    ORDER BY v.supply_model, v.registration_no;

-- VehicleRepository.save()
PREPARE vehiclerepository_save_1 AS
INSERT INTO vehicles (registration_no, type_id, make_model, colour, supply_model, owner_id,
    roadworthy_expiry, insurance_expiry)
    VALUES ($1, (SELECT type_id FROM vehicle_types WHERE type_name = $2), $3, $4, $5, $6, $7, $8)
    RETURNING vehicle_id;
PREPARE vehiclerepository_save_2 AS
UPDATE vehicles SET registration_no = $1, type_id = (SELECT type_id FROM vehicle_types WHERE type_name = $2),
    make_model = $3, colour = $4, supply_model = $5, owner_id = $6,
    roadworthy_expiry = $7, insurance_expiry = $8
    WHERE vehicle_id = $9;

-- VehicleRepository.decide()
-- The app runs this stored procedure (values filled in by the app):
-- CALL sp_decide_vehicle($1, $2);

-- VehicleRepository.owners()
PREPARE vehiclerepository_owners AS
SELECT o.*, COUNT(v.vehicle_id) AS vehicles FROM vehicle_owners o
    LEFT JOIN vehicles v ON v.owner_id = o.owner_id GROUP BY o.owner_id ORDER BY o.full_name;

-- VehicleRepository.add_owner()
PREPARE vehiclerepository_add_owner AS
INSERT INTO vehicle_owners (full_name, phone, agreement_ref, agreement_date)
    VALUES ($1, $2, $3, $4) RETURNING owner_id;

-- =====================================================================
-- CampusRepository
-- =====================================================================

-- CampusRepository.fetch_all()
PREPARE campusrepository_fetch_all AS
SELECT c.*, (SELECT COUNT(*) FROM pickup_points p WHERE p.campus_id = c.campus_id) AS pickup_points,
    (SELECT COUNT(*) FROM routes r WHERE r.campus_id = c.campus_id) AS routes,
    (SELECT COUNT(*) FROM users u WHERE u.campus_id = c.campus_id AND u.role = 'Passenger') AS passengers
    FROM campuses c ORDER BY c.launch_phase, c.campus_id;

-- CampusRepository.pickup_points()
PREPARE campusrepository_pickup_points AS
SELECT p.*, c.campus_code FROM pickup_points p JOIN campuses c ON p.campus_id = c.campus_id
    ORDER BY c.campus_id, p.point_id;

-- CampusRepository.routes()
PREPARE campusrepository_routes AS
SELECT r.route_id, c.campus_code, z.zone_name, z.city, r.distance_km
    FROM routes r JOIN campuses c ON r.campus_id = c.campus_id JOIN zones z ON r.zone_id = z.zone_id
    ORDER BY c.campus_id, r.distance_km;

-- CampusRepository.vehicle_types()
PREPARE campusrepository_vehicle_types AS
SELECT * FROM vehicle_types ORDER BY type_id;

-- CampusRepository.revenue_models()
PREPARE campusrepository_revenue_models AS
SELECT * FROM revenue_models ORDER BY company_pct;

-- CampusRepository.update_rates()
PREPARE campusrepository_update_rates AS
UPDATE vehicle_types SET base_fare = $1, per_km_rate = $2, minimum_fare = $3 WHERE type_id = $4;

-- CampusRepository.add_pickup_point()
PREPARE campusrepository_add_pickup_point AS
INSERT INTO pickup_points (campus_id, point_name, description, is_standby)
    VALUES ((SELECT campus_id FROM campuses WHERE campus_code = $1), $2, $3, $4);

-- CampusRepository.add_route(): Adds the zone first if it is new, then the route (one transaction).
PREPARE campusrepository_add_route_1 AS
INSERT INTO zones (zone_name, city) VALUES ($1, (SELECT city FROM campuses WHERE campus_code = $2))
    ON CONFLICT (zone_name) DO NOTHING;
PREPARE campusrepository_add_route_2 AS
INSERT INTO routes (campus_id, zone_id, distance_km)
    VALUES ((SELECT campus_id FROM campuses WHERE campus_code = $1),
    (SELECT zone_id FROM zones WHERE zone_name = $2), $3);

-- CampusRepository.update_campus_status()
PREPARE campusrepository_update_campus_status AS
UPDATE campuses SET status = $1 WHERE campus_id = $2;

-- CampusRepository.estimate()
PREPARE campusrepository_estimate AS
SELECT fn_estimate_fare($1, $2) AS fare;

-- =====================================================================
-- RideRepository
-- =====================================================================

-- RideRepository.fetch_one()
PREPARE riderepository_fetch_one AS
SELECT * FROM v_ride_details WHERE ride_id = $1;

-- RideRepository.live()
PREPARE riderepository_live AS
SELECT * FROM v_ride_details WHERE status IN ('Requested', 'Accepted', 'In Progress')
    ORDER BY COALESCE(scheduled_for, requested_at);

-- RideRepository.passengers_of()
PREPARE riderepository_passengers_of AS
SELECT rp.passenger_id, u.full_name, u.phone, rp.seats, rp.fare_share, rp.booked_at,
    (p.payment_id IS NOT NULL) AS paid
    FROM ride_passengers rp JOIN users u ON rp.passenger_id = u.user_id
    LEFT JOIN payments p ON p.ride_id = rp.ride_id AND p.passenger_id = rp.passenger_id
    WHERE rp.ride_id = $1 ORDER BY rp.booked_at;

-- RideRepository.for_passenger()
PREPARE riderepository_for_passenger AS
SELECT v.*, rp.seats, rp.fare_share,
    (pay.payment_id IS NOT NULL) AS paid, rt.stars AS my_stars,
    EXISTS (SELECT 1 FROM complaints c WHERE c.ride_id = v.ride_id AND c.passenger_id = rp.passenger_id) AS complained
    FROM ride_passengers rp
    JOIN v_ride_details v ON v.ride_id = rp.ride_id
    LEFT JOIN payments pay ON pay.ride_id = rp.ride_id AND pay.passenger_id = rp.passenger_id
    LEFT JOIN ratings rt   ON rt.ride_id = rp.ride_id AND rt.passenger_id = rp.passenger_id
    WHERE rp.passenger_id = $1
    ORDER BY COALESCE(v.scheduled_for, v.requested_at) DESC;

-- RideRepository.for_driver()
PREPARE riderepository_for_driver AS
SELECT v.*, e.driver_amount FROM v_ride_details v LEFT JOIN ride_earnings e ON e.ride_id = v.ride_id
    WHERE v.driver_id = $1 ORDER BY COALESCE(v.scheduled_for, v.requested_at) DESC;

-- RideRepository.waiting_for_driver(): Requested rides a driver of this vehicle type could accept.
PREPARE riderepository_waiting_for_driver AS
SELECT * FROM v_ride_details WHERE status = 'Requested' AND type_id = $1 AND campus_code = $2
    ORDER BY COALESCE(scheduled_for, requested_at);

-- RideRepository.departure_board()
PREPARE riderepository_departure_board AS
SELECT * FROM v_departure_board ORDER BY scheduled_for;

-- RideRepository.request(): Stored procedure sp_request_ride. The pickup and drop-off are typed places; for a saved route the
-- The app runs this stored procedure (values filled in by the app):
-- CALL sp_request_ride($1, $2, $3, $4, $5, $6, $7, $8, $9, NULL);

-- RideRepository.match_driver(): Stored procedure sp_match_driver: the best-rated available driver is assigned.
-- The app runs this stored procedure (values filled in by the app):
-- CALL sp_match_driver($1, NULL);

-- RideRepository.accept(): A driver accepts a waiting request (trigger trg_ride_driver_check checks the driver and vehicle).
PREPARE riderepository_accept AS
UPDATE rides SET driver_id = $1, vehicle_id = $2, status = 'Accepted'
    WHERE ride_id = $3 AND status = 'Requested';

-- RideRepository.set_status()
-- The app runs this stored procedure (values filled in by the app):
-- CALL sp_update_ride_status($1, $2, $3);

-- RideRepository.join()
PREPARE riderepository_join AS
INSERT INTO ride_passengers (ride_id, passenger_id, seats) VALUES ($1, $2, $3);

-- RideRepository.leave(): A passenger leaves a shared ride; the others' shares are recalculated by a trigger.
PREPARE riderepository_leave_1 AS
SELECT status, (SELECT COUNT(*) FROM ride_passengers WHERE ride_id = $1) AS n FROM rides WHERE ride_id = $2;
PREPARE riderepository_leave_2 AS
UPDATE rides SET status = 'Cancelled', cancel_reason = 'Passenger cancelled' WHERE ride_id = $1;
PREPARE riderepository_leave_3 AS
DELETE FROM ride_passengers WHERE ride_id = $1 AND passenger_id = $2;

-- =====================================================================
-- FeedbackRepository
-- =====================================================================

-- FeedbackRepository.fetch_all()
PREPARE feedbackrepository_fetch_all AS
SELECT cp.*, pu.full_name AS passenger, pu.phone AS passenger_phone, r.ride_code,
    du.full_name AS driver, hu.full_name AS handler
    FROM complaints cp
    JOIN users pu      ON cp.passenger_id = pu.user_id
    LEFT JOIN rides r  ON cp.ride_id = r.ride_id
    LEFT JOIN users du ON r.driver_id = du.user_id
    LEFT JOIN users hu ON cp.handled_by = hu.user_id
    ORDER BY cp.status IN ('Resolved', 'Dismissed'), cp.created_at DESC;

-- FeedbackRepository.ratings()
PREPARE feedbackrepository_ratings AS
SELECT rt.rating_id, rt.created_at, r.ride_code, pu.full_name AS passenger, du.full_name AS driver,
    rt.stars, rt.comment
    FROM ratings rt JOIN rides r ON rt.ride_id = r.ride_id
    JOIN users pu ON rt.passenger_id = pu.user_id JOIN users du ON r.driver_id = du.user_id
    ORDER BY rt.created_at DESC;

-- FeedbackRepository.add_rating()
PREPARE feedbackrepository_add_rating AS
INSERT INTO ratings (ride_id, passenger_id, stars, comment) VALUES ($1, $2, $3, $4);

-- FeedbackRepository.add_complaint()
PREPARE feedbackrepository_add_complaint AS
INSERT INTO complaints (ride_id, passenger_id, category, description)
    VALUES ($1, $2, $3, $4) RETURNING complaint_id, status;

-- FeedbackRepository.investigate()
PREPARE feedbackrepository_investigate AS
UPDATE complaints SET status = 'Investigating', handled_by = $1 WHERE complaint_id = $2 AND status = 'Open';

-- FeedbackRepository.resolve()
-- The app runs this stored procedure (values filled in by the app):
-- CALL sp_resolve_complaint($1, $2, $3, $4, $5);

-- =====================================================================
-- FinanceRepository
-- =====================================================================

-- FinanceRepository.fetch_all(): Fare split of every completed ride.
PREPARE financerepository_fetch_all AS
SELECT e.*, r.ride_code, r.completed_at, u.full_name AS driver, v.registration_no
    FROM ride_earnings e JOIN rides r ON e.ride_id = r.ride_id
    JOIN users u ON r.driver_id = u.user_id JOIN vehicles v ON r.vehicle_id = v.vehicle_id
    ORDER BY r.completed_at DESC;

-- FinanceRepository.revenue_by_model()
PREPARE financerepository_revenue_by_model AS
SELECT * FROM v_revenue_by_model ORDER BY month DESC, model_name;

-- FinanceRepository.totals_by_model()
PREPARE financerepository_totals_by_model AS
SELECT m.model_name, COUNT(e.ride_id) AS rides, COALESCE(SUM(e.gross_fare), 0) AS gross,
    COALESCE(SUM(e.driver_amount), 0) AS drivers, COALESCE(SUM(e.owner_amount), 0) AS owners,
    COALESCE(SUM(e.company_amount), 0) AS kampuskar
    FROM revenue_models m LEFT JOIN ride_earnings e ON e.model_name = m.model_name
    GROUP BY m.model_name ORDER BY m.model_name;

-- FinanceRepository.settlements()
PREPARE financerepository_settlements AS
SELECT s.*, u.full_name AS driver, u.phone FROM commission_settlements s
    JOIN users u ON s.driver_id = u.user_id ORDER BY s.status = 'Settled', s.week_start DESC, u.full_name;

-- FinanceRepository.commission_owed()
PREPARE financerepository_commission_owed AS
SELECT * FROM v_commission_owed ORDER BY balance_owed DESC;

-- FinanceRepository.generate_week()
-- The app runs this stored procedure (values filled in by the app):
-- CALL sp_generate_weekly_settlements($1);

-- FinanceRepository.settle()
-- The app runs this stored procedure (values filled in by the app):
-- CALL sp_settle_commission($1, $2, $3, $4);

-- FinanceRepository.vehicle_profit()
PREPARE financerepository_vehicle_profit AS
SELECT * FROM v_vehicle_monthly_profit ORDER BY month DESC, supply_model, registration_no;

-- FinanceRepository.expenses()
PREPARE financerepository_expenses AS
SELECT x.*, v.registration_no, v.supply_model FROM vehicle_expenses x
    JOIN vehicles v ON x.vehicle_id = v.vehicle_id ORDER BY x.expense_date DESC, x.expense_id DESC;

-- FinanceRepository.add_expense()
PREPARE financerepository_add_expense AS
INSERT INTO vehicle_expenses (vehicle_id, expense_date, category, amount, notes) VALUES ($1, $2, $3, $4, $5);

-- FinanceRepository.payments()
PREPARE financerepository_payments AS
SELECT p.*, r.ride_code, u.full_name AS passenger FROM payments p
    JOIN rides r ON p.ride_id = r.ride_id JOIN users u ON p.passenger_id = u.user_id
    ORDER BY p.paid_at DESC;

-- FinanceRepository.unpaid()
PREPARE financerepository_unpaid AS
SELECT rp.ride_id, rp.passenger_id, r.ride_code, u.full_name AS passenger, rp.fare_share, r.completed_at
    FROM ride_passengers rp JOIN rides r ON rp.ride_id = r.ride_id JOIN users u ON rp.passenger_id = u.user_id
    LEFT JOIN payments p ON p.ride_id = rp.ride_id AND p.passenger_id = rp.passenger_id
    WHERE r.status = 'Completed' AND p.payment_id IS NULL ORDER BY r.completed_at;

-- FinanceRepository.record_payment()
PREPARE financerepository_record_payment AS
INSERT INTO payments (ride_id, passenger_id, amount, method) VALUES ($1, $2, $3, $4);

-- =====================================================================
-- ReportRepository
-- =====================================================================

-- ReportRepository.fetch_all()
PREPARE reportrepository_fetch_all AS
SELECT * FROM audit_log ORDER BY changed_at DESC, log_id DESC;

-- ReportRepository.dashboard()
PREPARE reportrepository_dashboard AS
SELECT
    (SELECT COUNT(*) FROM rides WHERE requested_at::DATE = CURRENT_DATE)                       AS rides_today,
    (SELECT COUNT(*) FROM rides WHERE status IN ('Requested', 'Accepted', 'In Progress'))      AS live_rides,
    (SELECT COUNT(*) FROM rides WHERE status = 'Requested')                                     AS waiting,
    (SELECT COUNT(*) FROM v_available_drivers)                                                  AS drivers_free,
    (SELECT COUNT(*) FROM drivers WHERE is_online)                                              AS drivers_online,
    (SELECT COUNT(*) FROM drivers WHERE approval_status = 'Approved')                          AS drivers_approved,
    (SELECT COUNT(*) FROM v_pending_approvals)                                                  AS pending,
    (SELECT COUNT(*) FROM complaints WHERE status IN ('Open', 'Investigating'))                AS complaints_open,
    (SELECT COALESCE(SUM(company_amount), 0) FROM ride_earnings e JOIN rides r ON e.ride_id = r.ride_id
    WHERE DATE_TRUNC('month', r.completed_at) = DATE_TRUNC('month', CURRENT_DATE))           AS income_month,
    (SELECT COALESCE(SUM(balance_owed), 0) FROM v_commission_owed)                             AS commission_owed,
    (SELECT ROUND(AVG(stars), 2) FROM ratings)                                                 AS avg_rating;

-- ReportRepository.daily_rides()
PREPARE reportrepository_daily_rides (int) AS
SELECT d::DATE AS day, COUNT(r.ride_id) FILTER (WHERE r.status = 'Completed') AS completed
    FROM GENERATE_SERIES(CURRENT_DATE - $1 + 1, CURRENT_DATE, INTERVAL '1 day') d
    LEFT JOIN rides r ON r.completed_at::DATE = d::DATE
    GROUP BY d ORDER BY d;

-- ReportRepository.campus_kpis()
PREPARE reportrepository_campus_kpis AS
SELECT * FROM fn_campus_kpis($1, $2, $3);

-- ReportRepository.rides_by_destination()
PREPARE reportrepository_rides_by_destination AS
SELECT destination, COUNT(*) AS rides FROM v_ride_details WHERE status = 'Completed'
    GROUP BY destination ORDER BY rides DESC LIMIT 8;

-- ReportRepository.rides_by_slot()
PREPARE reportrepository_rides_by_slot AS
SELECT fn_departure_slot(COALESCE(scheduled_for, requested_at)) AS slot, COUNT(*) AS rides
    FROM rides WHERE status = 'Completed' GROUP BY 1;

-- ReportRepository.pending_approvals()
PREPARE reportrepository_pending_approvals AS
SELECT * FROM v_pending_approvals;

-- ReportRepository.sms_outbox()
PREPARE reportrepository_sms_outbox_1 AS
SELECT s.*, u.full_name, u.phone FROM sms_outbox s JOIN users u ON s.user_id = u.user_id
    WHERE s.user_id = $1 ORDER BY s.sms_id DESC;
PREPARE reportrepository_sms_outbox_2 AS
SELECT s.*, u.full_name, u.phone FROM sms_outbox s JOIN users u ON s.user_id = u.user_id
    ORDER BY s.sms_id DESC;

-- ReportRepository.mark_sms_sent()
PREPARE reportrepository_mark_sms_sent AS
UPDATE sms_outbox SET status = 'Sent' WHERE status = 'Queued';

-- =====================================================================
-- PlaceRepository
-- =====================================================================

-- PlaceRepository.fetch_all()
PREPARE placerepository_fetch_all AS
SELECT * FROM places ORDER BY looked_up_at DESC;

-- PlaceRepository.find()
PREPARE placerepository_find AS
SELECT * FROM places WHERE place_key = $1;

-- PlaceRepository.save()
PREPARE placerepository_save AS
INSERT INTO places (place_key, display_name, latitude, longitude) VALUES ($1, $2, $3, $4)
    ON CONFLICT (place_key) DO NOTHING;

-- 78 prepared queries and 8 stored-procedure calls. Remove them again:
DEALLOCATE ALL;
