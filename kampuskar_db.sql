/* =====================================================================
   KAMPUSKAR - CAMPUS RIDE-HAILING AND TRANSPORT MANAGEMENT SYSTEM
   POSTGRESQL DATABASE
   DCOMP 114 Database Systems - Final Group Project
   (Backend for the PROG211 OOP 1 Python/PyQt6 application)

   Database name : kampuskar_db
   DBMS          : PostgreSQL 14 or later (tested on 16)

   ORDER OF THIS SCRIPT
     PART 1  - Create database
     PART 2  - Create tables (keys, relationships, constraints)
     PART 3  - Insert sample data
     PART 4  - Update statements
     PART 5  - Join queries
     PART 6  - Functions
     PART 7  - Triggers
     PART 8  - Views
     PART 9  - Indexes
     PART 10 - Stored procedures
     PART 11 - Transactions (BEGIN, COMMIT, ROLLBACK, SAVEPOINT)
     PART 12 - Testing queries
   ===================================================================== */


/* =====================================================================
   PART 1 - CREATE DATABASE
   Run these two lines first (in pgAdmin: run them on the "postgres"
   database), then open a new Query Tool on kampuskar_db and run the rest.
   ===================================================================== */
-- DROP DATABASE IF EXISTS kampuskar_db;
-- CREATE DATABASE kampuskar_db;


/* =====================================================================
   PART 2 - CREATE TABLES
   The tables are dropped first so that the script can be run again
   from the beginning without errors.
   ===================================================================== */
DROP TABLE IF EXISTS places                 CASCADE;
DROP TABLE IF EXISTS audit_log              CASCADE;
DROP TABLE IF EXISTS sms_outbox             CASCADE;
DROP TABLE IF EXISTS vehicle_expenses       CASCADE;
DROP TABLE IF EXISTS complaints             CASCADE;
DROP TABLE IF EXISTS ratings                CASCADE;
DROP TABLE IF EXISTS commission_settlements CASCADE;
DROP TABLE IF EXISTS ride_earnings          CASCADE;
DROP TABLE IF EXISTS payments               CASCADE;
DROP TABLE IF EXISTS ride_passengers        CASCADE;
DROP TABLE IF EXISTS rides                  CASCADE;
DROP TABLE IF EXISTS driver_assignments     CASCADE;
DROP TABLE IF EXISTS vehicles               CASCADE;
DROP TABLE IF EXISTS vehicle_owners         CASCADE;
DROP TABLE IF EXISTS drivers                CASCADE;
DROP TABLE IF EXISTS passengers             CASCADE;
DROP TABLE IF EXISTS users                  CASCADE;
DROP TABLE IF EXISTS revenue_models         CASCADE;
DROP TABLE IF EXISTS vehicle_types          CASCADE;
DROP TABLE IF EXISTS routes                 CASCADE;
DROP TABLE IF EXISTS zones                  CASCADE;
DROP TABLE IF EXISTS pickup_points          CASCADE;
DROP TABLE IF EXISTS campuses               CASCADE;
DROP SEQUENCE IF EXISTS ride_code_seq;


-- ---------------------------------------------------------------------
-- A. CAMPUSES, PICKUP POINTS AND ROUTES
-- ---------------------------------------------------------------------

-- 1. CAMPUSES: where KampusKar operates or plans to operate (report section 7)
CREATE TABLE campuses (
    campus_id       SERIAL       PRIMARY KEY,
    campus_code     VARCHAR(8)   NOT NULL UNIQUE CHECK (campus_code ~ '^[A-Z]{2,8}$'),
    campus_name     VARCHAR(80)  NOT NULL UNIQUE,
    city            VARCHAR(30)  NOT NULL,
    status          VARCHAR(10)  NOT NULL DEFAULT 'Planned'
        CHECK (status IN ('Pilot', 'Active', 'Planned')),
    launch_phase    SMALLINT     NOT NULL CHECK (launch_phase BETWEEN 1 AND 4)
);

-- 2. PICKUP_POINTS: designated pickup and standby points on each campus
CREATE TABLE pickup_points (
    point_id        SERIAL       PRIMARY KEY,
    campus_id       INT          NOT NULL REFERENCES campuses(campus_id) ON DELETE CASCADE,
    point_name      VARCHAR(60)  NOT NULL,
    description     VARCHAR(150),
    is_standby      BOOLEAN      NOT NULL DEFAULT FALSE,   -- drivers wait here at peak times
    UNIQUE (campus_id, point_name)
);

-- 3. ZONES: destination areas passengers travel to (Jui, Lumley ...)
CREATE TABLE zones (
    zone_id         SERIAL       PRIMARY KEY,
    zone_name       VARCHAR(40)  NOT NULL UNIQUE,
    city            VARCHAR(30)  NOT NULL
);

-- 4. ROUTES: distance from a campus to a destination zone
CREATE TABLE routes (
    route_id        SERIAL        PRIMARY KEY,
    campus_id       INT           NOT NULL REFERENCES campuses(campus_id) ON DELETE CASCADE,
    zone_id         INT           NOT NULL REFERENCES zones(zone_id),
    distance_km     NUMERIC(5,1)  NOT NULL CHECK (distance_km > 0),
    UNIQUE (campus_id, zone_id)
);


-- ---------------------------------------------------------------------
-- B. FARES AND REVENUE MODELS
-- ---------------------------------------------------------------------

-- 5. VEHICLE_TYPES: fare rates and seat limits (report section 5)
--    fare = base fare + rate per km x distance, but never below the minimum fare
CREATE TABLE vehicle_types (
    type_id         SERIAL        PRIMARY KEY,
    type_name       VARCHAR(20)   NOT NULL UNIQUE CHECK (type_name IN ('Kekeh', 'Taxi', 'Private Car')),
    base_fare       NUMERIC(8,2)  NOT NULL CHECK (base_fare >= 0),
    per_km_rate     NUMERIC(8,2)  NOT NULL CHECK (per_km_rate >= 0),
    minimum_fare    NUMERIC(8,2)  NOT NULL CHECK (minimum_fare >= 0),
    max_passengers  SMALLINT      NOT NULL CHECK (max_passengers BETWEEN 1 AND 8)
);

-- 6. REVENUE_MODELS: how a fare is split under each vehicle-supply model (report section 4)
CREATE TABLE revenue_models (
    model_name      VARCHAR(15)   PRIMARY KEY CHECK (model_name IN ('Independent', 'Partnership', 'Company')),
    description     VARCHAR(120)  NOT NULL,
    driver_pct      NUMERIC(5,2)  NOT NULL CHECK (driver_pct  BETWEEN 0 AND 100),
    owner_pct       NUMERIC(5,2)  NOT NULL CHECK (owner_pct   BETWEEN 0 AND 100),
    company_pct     NUMERIC(5,2)  NOT NULL CHECK (company_pct BETWEEN 0 AND 100),
    CHECK (driver_pct + owner_pct + company_pct = 100)
);


-- ---------------------------------------------------------------------
-- C. PEOPLE: one USERS table, with extra tables for passengers and drivers
-- ---------------------------------------------------------------------

-- 7. USERS: everyone who signs in (passengers, drivers, campus coordinators, administrators)
CREATE TABLE users (
    user_id         SERIAL       PRIMARY KEY,
    full_name       VARCHAR(80)  NOT NULL,
    phone           VARCHAR(9)   NOT NULL UNIQUE CHECK (phone ~ '^0[0-9]{8}$'),   -- e.g. 076512340
    email           VARCHAR(80)  UNIQUE CHECK (email LIKE '%_@_%._%'),
    password_hash   CHAR(64)     NOT NULL,                                      -- SHA-256, never the password
    role            VARCHAR(12)  NOT NULL CHECK (role IN ('Passenger', 'Driver', 'Coordinator', 'Admin')),
    campus_id       INT          REFERENCES campuses(campus_id),
    account_status  VARCHAR(10)  NOT NULL DEFAULT 'Active' CHECK (account_status IN ('Active', 'Suspended')),
    created_at      TIMESTAMP    NOT NULL DEFAULT NOW()
);

-- 8. PASSENGERS: extra details of users whose role is Passenger
CREATE TABLE passengers (
    passenger_id    INT          PRIMARY KEY REFERENCES users(user_id) ON DELETE CASCADE,
    university_id   VARCHAR(20)  UNIQUE,
    category        VARCHAR(10)  NOT NULL CHECK (category IN ('Student', 'Lecturer', 'Staff'))
);

-- 9. DRIVERS: extra details of users whose role is Driver.
--    A driver receives no bookings until approval_status = 'Approved'.
CREATE TABLE drivers (
    driver_id       INT           PRIMARY KEY REFERENCES users(user_id) ON DELETE CASCADE,
    licence_no      VARCHAR(20)   NOT NULL UNIQUE,
    licence_expiry  DATE          NOT NULL,
    employment_type VARCHAR(12)   NOT NULL CHECK (employment_type IN ('Independent', 'Employed')),
    approval_status VARCHAR(10)   NOT NULL DEFAULT 'Pending'
        CHECK (approval_status IN ('Pending', 'Approved', 'Rejected', 'Suspended')),
    approved_by     INT           REFERENCES users(user_id),
    approved_at     TIMESTAMP,
    is_online       BOOLEAN       NOT NULL DEFAULT FALSE,
    rating_avg      NUMERIC(3,2)  NOT NULL DEFAULT 0 CHECK (rating_avg BETWEEN 0 AND 5),
    rating_count    INT           NOT NULL DEFAULT 0 CHECK (rating_count >= 0),
    CHECK (approval_status <> 'Approved' OR approved_at IS NOT NULL)
);


-- ---------------------------------------------------------------------
-- D. VEHICLES
-- ---------------------------------------------------------------------

-- 10. VEHICLE_OWNERS: owners in the vehicle-owner partnership model (25% / 75%)
CREATE TABLE vehicle_owners (
    owner_id        SERIAL       PRIMARY KEY,
    full_name       VARCHAR(80)  NOT NULL,
    phone           VARCHAR(9)   NOT NULL UNIQUE CHECK (phone ~ '^0[0-9]{8}$'),
    agreement_ref   VARCHAR(20)  NOT NULL UNIQUE,                -- written partnership agreement
    agreement_date  DATE         NOT NULL
);

-- 11. VEHICLES: every kekeh, taxi and private car, with its supply model.
--     A partnership vehicle must have an owner; other vehicles must not.
CREATE TABLE vehicles (
    vehicle_id        SERIAL       PRIMARY KEY,
    registration_no   VARCHAR(12)  NOT NULL UNIQUE,
    type_id           INT          NOT NULL REFERENCES vehicle_types(type_id),
    make_model        VARCHAR(40)  NOT NULL,
    colour            VARCHAR(20)  NOT NULL,
    supply_model      VARCHAR(15)  NOT NULL REFERENCES revenue_models(model_name),
    owner_id          INT          REFERENCES vehicle_owners(owner_id),
    roadworthy_expiry DATE         NOT NULL,
    insurance_expiry  DATE         NOT NULL,
    approval_status   VARCHAR(10)  NOT NULL DEFAULT 'Pending'
        CHECK (approval_status IN ('Pending', 'Approved', 'Rejected')),
    CHECK ((supply_model = 'Partnership') = (owner_id IS NOT NULL))
);

-- 12. DRIVER_ASSIGNMENTS: which driver drives which vehicle, and when
--     (end_date NULL = current assignment)
CREATE TABLE driver_assignments (
    assignment_id   SERIAL  PRIMARY KEY,
    driver_id       INT     NOT NULL REFERENCES drivers(driver_id) ON DELETE CASCADE,
    vehicle_id      INT     NOT NULL REFERENCES vehicles(vehicle_id) ON DELETE CASCADE,
    start_date      DATE    NOT NULL,
    end_date        DATE,
    CHECK (end_date IS NULL OR end_date >= start_date)
);


-- ---------------------------------------------------------------------
-- E. RIDES
-- ---------------------------------------------------------------------

-- Ride codes look like KK-00001
CREATE SEQUENCE ride_code_seq START 1;

-- 13. RIDES: every private or shared journey.
--     Status flow: Requested -> Accepted -> In Progress -> Completed (or Cancelled)
--     distance_km and estimated_fare are copied at booking time, so a later change
--     of route distance or fare rates does not change the history of old rides.
CREATE TABLE rides (
    ride_id          SERIAL        PRIMARY KEY,
    ride_code        VARCHAR(8)    NOT NULL UNIQUE
        DEFAULT ('KK-' || LPAD(NEXTVAL('ride_code_seq')::TEXT, 5, '0'))
        CHECK (ride_code ~ '^KK-[0-9]{5}$'),
    ride_type        VARCHAR(8)    NOT NULL CHECK (ride_type IN ('Private', 'Shared')),
    campus_id        INT           NOT NULL REFERENCES campuses(campus_id),      -- campus whose drivers serve the ride
    pickup_location  VARCHAR(120)  NOT NULL CHECK (LENGTH(TRIM(pickup_location)) >= 2),   -- typed by the passenger
    dropoff_location VARCHAR(120)  NOT NULL CHECK (LENGTH(TRIM(dropoff_location)) >= 2),  -- e.g. 'Calaba Town' or 'Main Gate'
    pickup_point_id  INT           REFERENCES pickup_points(point_id),           -- set when one end is a campus pickup point
    route_id         INT           REFERENCES routes(route_id),                  -- set when the trip is a saved route
    type_id          INT           NOT NULL REFERENCES vehicle_types(type_id),   -- vehicle type requested
    driver_id        INT           REFERENCES drivers(driver_id),
    vehicle_id       INT           REFERENCES vehicles(vehicle_id),
    scheduled_for    TIMESTAMP,                                  -- shared 'board and go' departures
    distance_km      NUMERIC(5,1)  NOT NULL CHECK (distance_km > 0),
    estimated_fare   NUMERIC(8,2)  NOT NULL CHECK (estimated_fare >= 0),
    final_fare       NUMERIC(8,2)  CHECK (final_fare >= 0),
    status           VARCHAR(12)   NOT NULL DEFAULT 'Requested'
        CHECK (status IN ('Requested', 'Accepted', 'In Progress', 'Completed', 'Cancelled')),
    requested_at     TIMESTAMP     NOT NULL DEFAULT NOW(),
    accepted_at      TIMESTAMP,
    started_at       TIMESTAMP,
    completed_at     TIMESTAMP,
    cancelled_at     TIMESTAMP,
    cancel_reason    VARCHAR(150),
    CHECK (status IN ('Requested', 'Cancelled') OR (driver_id IS NOT NULL AND vehicle_id IS NOT NULL)),
    CHECK (status <> 'Completed' OR final_fare IS NOT NULL),
    CHECK (accepted_at  IS NULL OR accepted_at  >= requested_at),
    CHECK (completed_at IS NULL OR completed_at >= started_at)
);

-- 14. RIDE_PASSENGERS: who travels on each ride and their share of the fare.
--     A private ride has one row; a shared ride has one row per passenger.
CREATE TABLE ride_passengers (
    ride_id         INT           NOT NULL REFERENCES rides(ride_id) ON DELETE CASCADE,
    passenger_id    INT           NOT NULL REFERENCES passengers(passenger_id),
    seats           SMALLINT      NOT NULL DEFAULT 1 CHECK (seats BETWEEN 1 AND 4),
    fare_share      NUMERIC(8,2)  NOT NULL DEFAULT 0 CHECK (fare_share >= 0),
    booked_at       TIMESTAMP     NOT NULL DEFAULT NOW(),
    PRIMARY KEY (ride_id, passenger_id)
);

-- 15. PAYMENTS: what each passenger paid for a completed ride
CREATE TABLE payments (
    payment_id      SERIAL        PRIMARY KEY,
    ride_id         INT           NOT NULL,
    passenger_id    INT           NOT NULL,
    amount          NUMERIC(8,2)  NOT NULL CHECK (amount > 0),
    method          VARCHAR(15)   NOT NULL CHECK (method IN ('Cash', 'Orange Money', 'Afrimoney')),
    paid_at         TIMESTAMP     NOT NULL DEFAULT NOW(),
    UNIQUE (ride_id, passenger_id),
    FOREIGN KEY (ride_id, passenger_id) REFERENCES ride_passengers(ride_id, passenger_id) ON DELETE CASCADE
);


-- ---------------------------------------------------------------------
-- F. MONEY: EARNINGS, COMMISSION SETTLEMENTS AND VEHICLE COSTS
-- ---------------------------------------------------------------------

-- 16. RIDE_EARNINGS: how the fare of each completed ride was divided
CREATE TABLE ride_earnings (
    ride_id         INT           PRIMARY KEY REFERENCES rides(ride_id) ON DELETE CASCADE,
    model_name      VARCHAR(15)   NOT NULL REFERENCES revenue_models(model_name),
    gross_fare      NUMERIC(8,2)  NOT NULL CHECK (gross_fare >= 0),
    driver_amount   NUMERIC(8,2)  NOT NULL CHECK (driver_amount  >= 0),
    owner_amount    NUMERIC(8,2)  NOT NULL CHECK (owner_amount   >= 0),
    company_amount  NUMERIC(8,2)  NOT NULL CHECK (company_amount >= 0),
    recorded_at     TIMESTAMP     NOT NULL DEFAULT NOW(),
    CHECK (driver_amount + owner_amount + company_amount = gross_fare)
);

-- 17. COMMISSION_SETTLEMENTS: weekly settlement of the 5% commission that
--     independent drivers owe after cash rides (paid by mobile money)
CREATE TABLE commission_settlements (
    settlement_id   SERIAL        PRIMARY KEY,
    driver_id       INT           NOT NULL REFERENCES drivers(driver_id),
    week_start      DATE          NOT NULL CHECK (EXTRACT(ISODOW FROM week_start) = 1),   -- a Monday
    week_end        DATE          NOT NULL,
    amount_due      NUMERIC(10,2) NOT NULL CHECK (amount_due >= 0),
    amount_paid     NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (amount_paid >= 0),
    method          VARCHAR(15)   CHECK (method IN ('Cash', 'Orange Money', 'Afrimoney')),
    reference       VARCHAR(30),
    status          VARCHAR(10)   NOT NULL DEFAULT 'Pending' CHECK (status IN ('Pending', 'Settled')),
    settled_at      TIMESTAMP,
    UNIQUE (driver_id, week_start),
    CHECK (week_end = week_start + 6),
    CHECK (status <> 'Settled' OR (amount_paid >= amount_due AND settled_at IS NOT NULL))
);

-- 18. VEHICLE_EXPENSES: running costs of company-fleet and partnership vehicles
CREATE TABLE vehicle_expenses (
    expense_id      SERIAL        PRIMARY KEY,
    vehicle_id      INT           NOT NULL REFERENCES vehicles(vehicle_id) ON DELETE CASCADE,
    expense_date    DATE          NOT NULL CHECK (expense_date <= CURRENT_DATE),
    category        VARCHAR(15)   NOT NULL
        CHECK (category IN ('Fuel', 'Maintenance', 'Insurance', 'Driver Pay', 'Repairs', 'Other')),
    amount          NUMERIC(10,2) NOT NULL CHECK (amount > 0),
    notes           VARCHAR(120)
);


-- ---------------------------------------------------------------------
-- G. FEEDBACK, MESSAGES AND HISTORY
-- ---------------------------------------------------------------------

-- 19. RATINGS: a passenger rates a completed ride (1 to 5 stars).
--     The driver is found through the ride, so it is not stored again here.
CREATE TABLE ratings (
    rating_id       SERIAL       PRIMARY KEY,
    ride_id         INT          NOT NULL,
    passenger_id    INT          NOT NULL,
    stars           SMALLINT     NOT NULL CHECK (stars BETWEEN 1 AND 5),
    comment         VARCHAR(200),
    created_at      TIMESTAMP    NOT NULL DEFAULT NOW(),
    UNIQUE (ride_id, passenger_id),
    FOREIGN KEY (ride_id, passenger_id) REFERENCES ride_passengers(ride_id, passenger_id) ON DELETE CASCADE
);

-- 20. COMPLAINTS: problems reported by passengers (fare, safety, lost item ...)
CREATE TABLE complaints (
    complaint_id    SERIAL        PRIMARY KEY,
    ride_id         INT           REFERENCES rides(ride_id) ON DELETE SET NULL,
    passenger_id    INT           NOT NULL REFERENCES passengers(passenger_id),
    category        VARCHAR(20)   NOT NULL CHECK (category IN
                    ('Fare', 'Safety', 'Driver Conduct', 'Lost Item', 'Vehicle Condition', 'App Problem', 'Other')),
    description     VARCHAR(300)  NOT NULL,
    status          VARCHAR(15)   NOT NULL DEFAULT 'Open'
        CHECK (status IN ('Open', 'Investigating', 'Resolved', 'Dismissed')),
    resolution      VARCHAR(300),
    handled_by      INT           REFERENCES users(user_id),
    created_at      TIMESTAMP     NOT NULL DEFAULT NOW(),
    resolved_at     TIMESTAMP,
    CHECK (status NOT IN ('Resolved', 'Dismissed') OR (resolution IS NOT NULL AND resolved_at IS NOT NULL))
);

-- 21. SMS_OUTBOX: SMS confirmations for users without mobile data (written by triggers)
CREATE TABLE sms_outbox (
    sms_id          SERIAL        PRIMARY KEY,
    user_id         INT           NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    ride_id         INT           REFERENCES rides(ride_id) ON DELETE SET NULL,
    message         VARCHAR(320)  NOT NULL,
    status          VARCHAR(8)    NOT NULL DEFAULT 'Queued' CHECK (status IN ('Queued', 'Sent')),
    created_at      TIMESTAMP     NOT NULL DEFAULT NOW()
);

-- 22. AUDIT_LOG: history of important changes (written by triggers)
CREATE TABLE audit_log (
    log_id          SERIAL        PRIMARY KEY,
    table_name      VARCHAR(30)   NOT NULL,
    record_id       INT           NOT NULL,
    action          VARCHAR(40)   NOT NULL,
    old_value       VARCHAR(120),
    new_value       VARCHAR(120),
    changed_by      VARCHAR(60)   NOT NULL DEFAULT CURRENT_USER,
    changed_at      TIMESTAMP     NOT NULL DEFAULT NOW()
);


-- 23. PLACES: the map position of every address that has been looked up on
--     OpenStreetMap, saved so the same address is found at once next time
--     (also without internet). The CHECK keeps every position inside Sierra Leone.
CREATE TABLE places (
    place_id        SERIAL        PRIMARY KEY,
    place_key       VARCHAR(160)  NOT NULL UNIQUE,      -- the address as typed, tidied ('allen town, freetown')
    display_name    VARCHAR(300)  NOT NULL,             -- the name OpenStreetMap gave it
    latitude        NUMERIC(9,6)  NOT NULL CHECK (latitude  BETWEEN 6.8 AND 10.1),
    longitude       NUMERIC(9,6)  NOT NULL CHECK (longitude BETWEEN -13.4 AND -10.2),
    source          VARCHAR(20)   NOT NULL DEFAULT 'OpenStreetMap' CHECK (source IN ('OpenStreetMap', 'Manual')),
    looked_up_at    TIMESTAMP     NOT NULL DEFAULT NOW()
);


/* =====================================================================
   PART 3 - INSERT SAMPLE DATA
   Names, phone numbers, registration numbers and agreements are fictional.
   Distances are planning estimates from each campus. Fare rates
   and revenue shares are the figures in the KampusKar report.
   Rides from 2 November to 3 December 2026 are history; a few rides are
   created relative to NOW() so the dashboard always shows live activity.
   ===================================================================== */

-- Campuses: every campus is served; Limkokwing was the pilot and launch_phase records the roll-out order
INSERT INTO campuses (campus_code, campus_name, city, status, launch_phase) VALUES
('LUCT'  , 'Limkokwing University of Creative Technology'     , 'Freetown', 'Pilot' , 2),
('FBC'   , 'Fourah Bay College'                               , 'Freetown', 'Active', 3),
('IPAM'  , 'Institute of Public Administration and Management', 'Freetown', 'Active', 3),
('COMAHS', 'College of Medicine and Allied Health Sciences'   , 'Freetown', 'Active', 3),
('MMTU'  , 'Milton Margai Technical University'               , 'Freetown', 'Active', 3),
('NUBO'  , 'Njala University Bo Campus'                       , 'Bo'      , 'Active', 4),
('ETU'   , 'Eastern Technical University'                     , 'Kenema'  , 'Active', 4),
('UNIMAK', 'University of Makeni'                             , 'Makeni'  , 'Active', 4);

-- Pickup points: the gate of every campus (Limkokwing also has its car park)
INSERT INTO pickup_points (campus_id, point_name, description, is_standby) VALUES
(1, 'Main Gate', 'Main entrance on the campus road; drivers wait here'           , TRUE),
(1, 'Car Park' , 'Campus car park; standby point after evening and night classes', TRUE),
(2, 'Main Gate', 'Main gate on Mount Aureol; drivers wait here'                  , TRUE),
(3, 'Main Gate', 'Main gate of IPAM; drivers wait here'                          , TRUE),
(4, 'Main Gate', 'Main gate of COMAHS; drivers wait here'                        , TRUE),
(5, 'Main Gate', 'Main gate of MMTU; drivers wait here'                          , TRUE),
(6, 'Main Gate', 'Main gate of Njala University Bo campus; drivers wait here'    , TRUE),
(7, 'Main Gate', 'Main gate of Eastern Technical University; drivers wait here'  , TRUE),
(8, 'Main Gate', 'Main gate of the University of Makeni; drivers wait here'      , TRUE);

-- Destination zones
INSERT INTO zones (zone_name, city) VALUES
('Tower Hill'                , 'Freetown'),
('Murray Town'               , 'Freetown'),
('Congo Cross'               , 'Freetown'),
('Hill Station'              , 'Freetown'),
('Kissy'                     , 'Freetown'),
('Lumley'                    , 'Freetown'),
('Aberdeen'                  , 'Freetown'),
('Wellington'                , 'Freetown'),
('Goderich'                  , 'Freetown'),
('Calaba Town'               , 'Freetown'),
('Jui'                       , 'Freetown'),
('Waterloo'                  , 'Western Area Rural'),
('Bo Town Centre'            , 'Bo'),
('Bo Lorry Park'             , 'Bo'),
('Bo Government Hospital'    , 'Bo'),
('Kenema Town Centre'        , 'Kenema'),
('Kenema Lorry Park'         , 'Kenema'),
('Kenema Government Hospital', 'Kenema'),
('Makeni Town Centre'        , 'Makeni'),
('Makeni Lorry Park'         , 'Makeni'),
('Makeni Government Hospital', 'Makeni'),
('Allen Town'                , 'Freetown'),
('Hamilton'                  , 'Freetown'),
('Dwazark'                   , 'Freetown'),
('Brookfields'               , 'Freetown'),
('Kingtom'                   , 'Freetown'),
('Wilberforce'               , 'Freetown'),
('Juba'                      , 'Freetown'),
('Kingharman Road'           , 'Freetown'),
('Regent'                    , 'Freetown'),
('Grafton'                   , 'Freetown'),
('Mountain Cut'              , 'Freetown'),
('Kossoh Town'               , 'Freetown');

-- Routes: distance in km from each campus (planning estimates)
INSERT INTO routes (campus_id, zone_id, distance_km) VALUES
(1, 1 , 3.0),
(1, 2 , 5.0),
(1, 3 , 6.0),
(1, 4 , 7.0),
(1, 5 , 8.0),
(1, 6 , 9.0),
(1, 7 , 10.0),
(1, 8 , 12.0),
(1, 9 , 16.0),
(1, 10, 15.0),
(1, 11, 18.0),
(1, 12, 28.0),
(2, 1 , 4.0),
(2, 3 , 7.0),
(2, 6 , 11.0),
(2, 5 , 6.0),
(2, 8 , 9.0),
(2, 7 , 9.0),
(2, 11, 14.0),
(2, 2 , 6.0),
(3, 3 , 4.0),
(3, 6 , 8.0),
(3, 5 , 6.0),
(3, 8 , 10.0),
(3, 7 , 7.0),
(3, 11, 16.0),
(4, 1 , 4.0),
(4, 3 , 3.0),
(4, 6 , 6.0),
(4, 5 , 9.0),
(4, 7 , 5.0),
(4, 8 , 13.0),
(5, 1 , 12.0),
(5, 3 , 9.0),
(5, 6 , 5.0),
(5, 7 , 6.0),
(5, 9 , 3.0),
(5, 2 , 8.0),
(6, 13, 4.0),
(6, 14, 3.0),
(6, 15, 5.0),
(7, 16, 3.0),
(7, 17, 4.0),
(7, 18, 5.0),
(8, 19, 4.0),
(8, 20, 3.0),
(8, 21, 5.0),
(1, 22, 17.0),
(1, 23, 19.0),
(1, 24, 6.0),
(1, 25, 4.0),
(1, 26, 4.0),
(1, 27, 7.0),
(1, 28, 11.0),
(1, 29, 5.0),
(1, 30, 9.0),
(1, 31, 23.0),
(1, 32, 4.0),
(1, 33, 20.0);

-- Fare rates in New Leones (SLE): 6 km = SLE 51 by kekeh, SLE 85 by taxi, SLE 124 by private car
INSERT INTO vehicle_types (type_name, base_fare, per_km_rate, minimum_fare, max_passengers) VALUES
('Kekeh'      , 15, 6 , 20, 3),
('Taxi'       , 25, 10, 35, 4),
('Private Car', 40, 14, 50, 4);

-- Vehicle-supply models and how a fare is divided
INSERT INTO revenue_models (model_name, description, driver_pct, owner_pct, company_pct) VALUES
('Independent', 'Driver owns or operates the vehicle; KampusKar takes a 5% commission'                  , 95.00, 0.00 , 5.00),
('Partnership', 'Owner receives 25% of fares; KampusKar keeps 75% and pays the driver and running costs', 0.00 , 25.00, 75.00),
('Company'    , 'KampusKar-owned fleet; KampusKar receives the full fare and pays all costs'            , 0.00 , 0.00 , 100.00);

-- Users. Demo passwords: Admin@123, Coord@123, Driver@123, Pass@123 (hash = SHA-256 of 'phone:password')
INSERT INTO users (full_name, phone, email, password_hash, role, campus_id, created_at) VALUES
('System Administrator', '076100001', 'admin@kampuskar.sl', '7809d465d68bd6fc73a3ba3b75d15474c0d6f683cb97a8520f051dd9cf0d59d2', 'Admin', 1, '2026-09-01 09:00'),
('Mariama Sesay', '076100002', 'mariama.sesay@kampuskar.sl', 'befeb79d6190582dfa8b07797c546cc7f23ccf59c149cf70caa9ed54ce17178f', 'Coordinator', 1, '2026-09-01 09:30'),
('Daniel Koroma', '076100003', 'daniel.koroma@kampuskar.sl', '232f532aba47b4b8c764fdd7828cfc66f758b51efa897d526d94fbd117777b76', 'Coordinator', 2, '2026-11-20 10:00'),
('Ibrahim Kamara', '077210011', NULL, 'cc49affa3a7c84b5810e96a0a118f2b41db7181b87a21b616f2fee83fd26acdc', 'Driver', 1, '2026-10-05 10:00'),
('Alusine Conteh', '077210012', NULL, '6c8a06dfddd2dc1eee5438d2a1432e5559404a6ed30c567b0435f393b9992eda', 'Driver', 1, '2026-10-05 10:00'),
('Mohamed Sesay', '077210013', NULL, '3d42189ef759673a981b7bd071dbe9faa3f5feb77d6235533d2f26c80707ceb6', 'Driver', 1, '2026-10-05 10:00'),
('Fatmata Koroma', '077210014', NULL, '43e24c90ee8e7c2a98e3cb2dda5426358c754d601c275147151439dd242d20de', 'Driver', 1, '2026-10-05 10:00'),
('Abu Bakarr Jalloh', '077210015', NULL, '7b4f76a6ddc7b42be6c954767affd1e96b7db364326262772ca0d6b7c0d2ccab', 'Driver', 1, '2026-10-05 10:00'),
('Joseph Turay', '077210016', NULL, '18d6421c85377d737955223d9fab2db5cc38a1ce0704d3626cf8e510bef14449', 'Driver', 1, '2026-10-05 10:00'),
('Samuel Kanu', '077210017', NULL, 'e794634cde60d2cb54edbe26fac574c146d4b584ba1e4f91543a5e0bbf270dc0', 'Driver', 1, '2026-10-05 10:00'),
('Hassan Bangura', '077210018', NULL, 'd7b755161013b5b7c95f14a163ef87d499054f4cd55fa626438821e434f6571e', 'Driver', 1, '2026-10-05 10:00'),
('Christiana Williams', '077210019', NULL, 'b1eb91a018c7b40833b966fd1f58046e8e372129f4831314de2160cd44053967', 'Driver', 1, '2026-10-05 10:00'),
('Alpha Kargbo', '077210020', NULL, 'b28d2026219452923c3bc7bb8488133e649aa22aff910007f8b0d2766538e2d6', 'Driver', 1, '2026-10-05 10:00'),
('Musa Fofanah', '077210021', NULL, '3c5ad8fce59e0ab4f5b52ae6b2e318b297d2c9d3d12bf17e7dcf3daad5539bcb', 'Driver', 1, '2026-10-05 10:00'),
('Mohamed Alpha Dumbuya', '078300101', NULL, '14a28c8bc353370ed755465cc6b2bc75828e84dc03a999e120b88d612be01c3d', 'Passenger', 1, '2026-10-20 12:00'),
('Aminata Conteh', '078300102', NULL, 'c7eb3a30879f1ae5a4166788bcf0064938a4301b34960be100d81d7ed47de8b0', 'Passenger', 1, '2026-10-20 12:00'),
('Fodaywai Kallon', '078300103', NULL, 'c70a845cfd1b3b6382067133815814109bcc3395a9bd80711e33008199b37949', 'Passenger', 1, '2026-10-20 12:00'),
('Isatu Jalloh', '078300104', NULL, '620be85ad07d58a27510641a9fc78993e51d24dbe225270d7b80447c87c5d8cd', 'Passenger', 1, '2026-10-20 12:00'),
('Mohamed Koroma', '078300105', NULL, '570f193fc03063c37d1da9be0f1325a6e9dcdaa180eff9385f0e57912babeb7a', 'Passenger', 1, '2026-10-20 12:00'),
('Kadiatu Bangura', '078300106', NULL, 'e515367f5eafb792e02277305abe800304a4c58fbac9d4a38829b0ccfd6224d9', 'Passenger', 1, '2026-10-20 12:00'),
('Emmanuel Cole', '078300107', NULL, 'c911e23e7613a0aabf081f42686d97bfcd8c9cf75dc44da378f1c179d6dae487', 'Passenger', 1, '2026-10-20 12:00'),
('Hawa Sesay', '078300108', NULL, 'd23db2873b5f33456c964388a3667b0ebf6071a8e128a2501c7703f12509d316', 'Passenger', 1, '2026-10-20 12:00'),
('Abdul Rahman Mansaray', '078300109', NULL, 'c532145583a2bea90a80cf95cc9fc3f6e5cbbb1a06d047cfe61c76477ccba8d9', 'Passenger', 1, '2026-10-20 12:00'),
('Zainab Turay', '078300110', NULL, '34330a5d7ab416acae6ca611e5d4d4d46f0b1e65063a804e9de8ef0aefa75b1e', 'Passenger', 1, '2026-10-20 12:00'),
('Mr. Sorie Kamara', '078300111', NULL, '7c9171cf6205b1a1259d3d60a88c5c257ffa5852f82dc0ae4e7856e19e8d1502', 'Passenger', 1, '2026-10-20 12:00'),
('Mrs. Josephine Davies', '078300112', NULL, '62b1c98b7c947e0682e71967c94572c88d49f1c2299e2781bde0a265eb5452f9', 'Passenger', 1, '2026-10-20 12:00'),
('Augustine Lebbie', '078300113', NULL, '74e2d1e6667c850220a257d635d987f22e85d0f73df88fab2706cca513d3749b', 'Passenger', 1, '2026-10-20 12:00'),
('Fatu Kanneh', '078300114', NULL, 'eddeefcfaefaa7d5418bda7384f1ddbe8d7a8a760424d7f9d2603a49fcb8ca9d', 'Passenger', 1, '2026-10-20 12:00'),
('Saidu Kamara', '077230001', NULL, '4d2e3f00260205af5080f9a7fce250e7cc64b0e1a86f91b3a385926737676110', 'Driver', 2, '2026-11-24 10:00'),
('Ishmael Conteh', '077230002', NULL, '8c14f370584b28a8a396cb1de5cf74d3bc1e8e8a1e9d7b782d11a48128e400b1', 'Driver', 2, '2026-11-24 10:00'),
('Aminata Turay', '077230003', NULL, '43bab8960de62c949d0707a00c172c20a8a49ef3ee98fb2a3c0fd99bfe73d484', 'Driver', 3, '2026-11-24 10:00'),
('Mohamed Bangura', '077230004', NULL, '0dece01b78b8ecc7e66e58bd9784f9bb5dbd0534de95f4e3207f3e45042e1429', 'Driver', 3, '2026-11-24 10:00'),
('Fatu Sesay', '077230005', NULL, 'e0200ae3461ca20722ed9c45aadd8e09d2925f79fbbe8302614643ea03a3cb3a', 'Driver', 4, '2026-11-24 10:00'),
('Abdul Kanu', '077230006', NULL, '266d8b3baed7dfba22b596cfe904d7fc085aebbc37621298d5b507224f38986f', 'Driver', 4, '2026-11-24 10:00'),
('Sheku Koroma', '077230007', NULL, 'bfd0ef23b736c6b8b48a9e184bedd369150bf256b16d8a707108cb8ced5cea3d', 'Driver', 5, '2026-11-24 10:00'),
('Mariatu Jalloh', '077230008', NULL, '489bcb5f01cfd20e0eee54875afe6f653c8879383acc77f2fbe65ba4229975d6', 'Driver', 5, '2026-11-24 10:00'),
('Lansana Fofanah', '077230009', NULL, '46164d104b70e6bf98ad596dddc924d29235e086b83ff38e42872bb1f5d7d0be', 'Driver', 6, '2026-11-24 10:00'),
('Brima Sandi', '077230010', NULL, 'f80a3e0d46de12e4c5695df6449ed99d77e1f0ae85b952f2c2a42b6d31af6a2f', 'Driver', 6, '2026-11-24 10:00'),
('Kadiatu Kallon', '077230011', NULL, 'cff0bdea73c743a34f0b6fecdddda4c81de238ee1473fe55c10466f4e64ac975', 'Driver', 7, '2026-11-24 10:00'),
('Momoh Lahai', '077230012', NULL, '9eae527a68f634687c10cd12e7f846ecad68b93dc6130466a90e13cccc6313b9', 'Driver', 7, '2026-11-24 10:00'),
('Ibrahim Mansaray', '077230013', NULL, 'b5d07c4e35145965081eb88cbe1e11f8939922784798b83185c953d99dba8c8e', 'Driver', 8, '2026-11-24 10:00'),
('Haja Kargbo', '077230014', NULL, 'f373077ffd89770357c32a6ececeef65599668ccb5c25f91f78b522aa917103d', 'Driver', 8, '2026-11-24 10:00'),
('Mabinty Koroma', '078400001', NULL, 'cd2f4d09f3636d17c3ba51183c204f4844dd4fc6b37f371d679722f57349ce80', 'Passenger', 2, '2026-11-26 12:00'),
('Alie Sesay', '078400002', NULL, 'a176f69e689d7790f91fce4c3da5b2cfa8ff0d393d0722dcab680b11c1e6c4f5', 'Passenger', 3, '2026-11-26 12:00'),
('Hawa Conteh', '078400003', NULL, '26b5c53dbc2de375570a7bdf461aeada55bdc27992b5de177a4131e4482a0e6a', 'Passenger', 4, '2026-11-26 12:00'),
('Osman Kamara', '078400004', NULL, '181e002f32659f7c74dd101de68892fdb7ccb6dbb8042a2dc033c6ef5151da98', 'Passenger', 5, '2026-11-26 12:00'),
('Sia Lebbie', '078400005', NULL, '01dbd335073c5c33b2fae732e57699d12073a7cd18124f8ce7c2fbdabd8ded94', 'Passenger', 6, '2026-11-26 12:00'),
('Tamba Saffa', '078400006', NULL, '576b78b2dafcc83422e04e71969776e3fd7310bc60a883b62d5f6692cba47038', 'Passenger', 7, '2026-11-26 12:00'),
('Zainab Sankoh', '078400007', NULL, '56ad5b11ddfa5b0cc84318577be021028ca523f958cacc851b83004f30062702', 'Passenger', 8, '2026-11-26 12:00');

-- Passenger details
INSERT INTO passengers (passenger_id, university_id, category) VALUES
(15, '905005866'     , 'Student'),
(16, '905004120'     , 'Student'),
(17, '905003377'     , 'Student'),
(18, '905006201'     , 'Student'),
(19, '905002945'     , 'Student'),
(20, '905005512'     , 'Student'),
(21, '905001888'     , 'Student'),
(22, '905006740'     , 'Student'),
(23, '905004467'     , 'Student'),
(24, '905003019'     , 'Student'),
(25, 'LUCT-L-0142'   , 'Lecturer'),
(26, 'LUCT-L-0217'   , 'Lecturer'),
(27, 'LUCT-S-0088'   , 'Staff'),
(28, 'LUCT-S-0131'   , 'Staff'),
(43, 'FBC-26-0412'   , 'Student'),
(44, 'IPAM-26-0233'  , 'Student'),
(45, 'COMAHS-26-0158', 'Student'),
(46, 'MMTU-26-0377'  , 'Student'),
(47, 'NUBO-26-0091'  , 'Student'),
(48, 'ETU-26-0120'   , 'Student'),
(49, 'UNIMAK-26-0264', 'Student');

-- Driver details: Alpha Kargbo is waiting for approval; Musa Fofanah was suspended after safety complaints
INSERT INTO drivers (driver_id, licence_no, licence_expiry, employment_type, approval_status, approved_by, approved_at, is_online) VALUES
(4 , 'SL-DL-118204', '2028-03-31', 'Independent', 'Approved' , 1   , '2026-10-12 11:00', TRUE),
(5 , 'SL-DL-120577', '2027-11-30', 'Independent', 'Approved' , 1   , '2026-10-12 11:00', TRUE),
(6 , 'SL-DL-109932', '2027-06-30', 'Independent', 'Approved' , 1   , '2026-10-12 11:00', TRUE),
(7 , 'SL-DL-131406', '2029-01-31', 'Independent', 'Approved' , 1   , '2026-10-12 11:00', TRUE),
(8 , 'SL-DL-125818', '2027-09-30', 'Independent', 'Approved' , 1   , '2026-10-12 11:00', TRUE),
(9 , 'SL-DL-114420', '2028-07-31', 'Employed'   , 'Approved' , 1   , '2026-10-12 11:00', TRUE),
(10, 'SL-DL-127765', '2027-12-31', 'Employed'   , 'Approved' , 1   , '2026-10-12 11:00', FALSE),
(11, 'SL-DL-103391', '2028-05-31', 'Employed'   , 'Approved' , 1   , '2026-10-12 11:00', TRUE),
(12, 'SL-DL-133017', '2029-04-30', 'Employed'   , 'Approved' , 1   , '2026-10-12 11:00', FALSE),
(13, 'SL-DL-140052', '2028-10-31', 'Independent', 'Pending'  , NULL, NULL              , FALSE),
(14, 'SL-DL-099870', '2027-02-28', 'Independent', 'Suspended', 1   , '2026-10-12 11:00', FALSE),
(29, 'SL-DL-300001', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(30, 'SL-DL-300002', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(31, 'SL-DL-300003', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(32, 'SL-DL-300004', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(33, 'SL-DL-300005', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(34, 'SL-DL-300006', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(35, 'SL-DL-300007', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(36, 'SL-DL-300008', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(37, 'SL-DL-300009', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(38, 'SL-DL-300010', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(39, 'SL-DL-300011', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(40, 'SL-DL-300012', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(41, 'SL-DL-300013', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE),
(42, 'SL-DL-300014', '2028-12-31', 'Independent', 'Approved' , 1   , '2026-11-28 11:00', TRUE);

-- Vehicle owners with written partnership agreements
INSERT INTO vehicle_owners (full_name, phone, agreement_ref, agreement_date) VALUES
('Alhaji Mansaray', '076450001', 'KK-PA-2026-001', '2026-09-15'),
('Hawa Bangura'   , '076450002', 'KK-PA-2026-002', '2026-09-22'),
('Patrick Cole'   , '076450003', 'KK-PA-2026-003', '2026-11-25');

-- Vehicles: independent, owner-partnership and KampusKar-owned (company) vehicles
INSERT INTO vehicles (registration_no, type_id, make_model, colour, supply_model, owner_id, roadworthy_expiry, insurance_expiry, approval_status) VALUES
('KE 4512' , 1, 'Bajaj RE'       , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 213' , 2, 'Toyota Corolla' , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 587' , 2, 'Nissan Sunny'   , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('APC 940' , 3, 'Toyota RAV4'    , 'Silver', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KE 7730' , 1, 'TVS King'       , 'Green' , 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 330' , 2, 'Toyota Corolla' , 'Yellow', 'Partnership', 1   , '2027-06-30', '2027-03-31', 'Approved'),
('KE 6108' , 1, 'Bajaj RE'       , 'Yellow', 'Partnership', 2   , '2027-06-30', '2027-03-31', 'Approved'),
('KKC 001' , 2, 'Toyota Corolla' , 'White' , 'Company'    , NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KKC 002' , 3, 'Hyundai Elantra', 'White' , 'Company'    , NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KE 9921' , 1, 'Bajaj RE'       , 'Blue'  , 'Independent', NULL, '2027-06-30', '2027-03-31', 'Pending'),
('AKT 765' , 2, 'Toyota Corolla' , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 812' , 2, 'Nissan Almera'  , 'Yellow', 'Partnership', 3   , '2027-06-30', '2027-03-31', 'Pending'),
('KE 3101' , 1, 'Bajaj RE'       , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 9101', 2, 'Toyota Corolla' , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KE 3102' , 1, 'TVS King'       , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 9102', 2, 'Toyota Corolla' , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KE 3103' , 1, 'Bajaj RE'       , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 9103', 2, 'Nissan Sunny'   , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KE 3104' , 1, 'TVS King'       , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 9104', 2, 'Toyota Corolla' , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KE 3105' , 1, 'Bajaj RE'       , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 9105', 2, 'Toyota Corolla' , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KE 3106' , 1, 'TVS King'       , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 9106', 2, 'Nissan Sunny'   , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('KE 3107' , 1, 'Bajaj RE'       , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved'),
('AKT 9107', 2, 'Toyota Corolla' , 'Yellow', 'Independent', NULL, '2027-06-30', '2027-03-31', 'Approved');

-- Driver assignments (Hassan Bangura drove KKC 002 in October, then moved to KKC 001)
INSERT INTO driver_assignments (driver_id, vehicle_id, start_date, end_date) VALUES
(11, 9 , '2026-10-01', '2026-10-31'),
(4 , 1 , '2026-10-15', NULL),
(5 , 2 , '2026-10-15', NULL),
(6 , 3 , '2026-10-15', NULL),
(7 , 4 , '2026-10-15', NULL),
(8 , 5 , '2026-10-15', NULL),
(9 , 6 , '2026-10-15', NULL),
(10, 7 , '2026-10-15', NULL),
(11, 8 , '2026-11-01', NULL),
(12, 9 , '2026-10-15', NULL),
(13, 10, '2026-10-15', NULL),
(14, 11, '2026-10-15', NULL),
(29, 13, '2026-11-28', NULL),
(30, 14, '2026-11-28', NULL),
(31, 15, '2026-11-28', NULL),
(32, 16, '2026-11-28', NULL),
(33, 17, '2026-11-28', NULL),
(34, 18, '2026-11-28', NULL),
(35, 19, '2026-11-28', NULL),
(36, 20, '2026-11-28', NULL),
(37, 21, '2026-11-28', NULL),
(38, 22, '2026-11-28', NULL),
(39, 23, '2026-11-28', NULL),
(40, 24, '2026-11-28', NULL),
(41, 25, '2026-11-28', NULL),
(42, 26, '2026-11-28', NULL);

-- Rides 2 November - 3 December 2026 (59 rides; ride codes KK-00001 onwards are set automatically)
INSERT INTO rides (ride_type, pickup_point_id, route_id, type_id, driver_id, vehicle_id, scheduled_for, distance_km, estimated_fare, final_fare, status, requested_at, accepted_at, started_at, completed_at, cancelled_at, cancel_reason, campus_id, pickup_location, dropoff_location) VALUES
('Private', 2, 1, 1, 4, 1, NULL, 3.0, 33.00, 33.00, 'Completed', '2026-11-02 08:40', '2026-11-02 08:45', '2026-11-02 08:54', '2026-11-02 09:08', NULL, NULL, 1, 'Car Park', 'Tower Hill'),
('Private', 2, 11, 2, NULL, NULL, NULL, 18.0, 205.00, NULL, 'Cancelled', '2026-11-02 18:30', NULL, NULL, NULL, '2026-11-02 18:48', 'Passenger changed plans', 1, 'Car Park', 'Jui'),
('Shared', 2, 6, 2, 9, 6, '2026-11-02 17:30', 9.0, 115.00, 115.00, 'Completed', '2026-11-02 16:39', '2026-11-02 16:44', '2026-11-02 17:30', '2026-11-02 17:56', NULL, NULL, 1, 'Car Park', 'Lumley'),
('Private', 1, 2, 2, 11, 8, NULL, 5.0, 75.00, 75.00, 'Completed', '2026-11-03 20:20', '2026-11-03 20:30', '2026-11-03 20:39', '2026-11-03 21:09', NULL, NULL, 1, 'Main Gate', 'Murray Town'),
('Private', 2, 7, 2, 14, 11, NULL, 10.0, 125.00, 125.00, 'Completed', '2026-11-03 17:40', '2026-11-03 17:44', '2026-11-03 17:48', '2026-11-03 18:24', NULL, NULL, 1, 'Car Park', 'Aberdeen'),
('Private', 2, 10, 1, 4, 1, NULL, 15.0, 105.00, 105.00, 'Completed', '2026-11-04 13:20', '2026-11-04 13:25', '2026-11-04 13:35', '2026-11-04 14:20', NULL, NULL, 1, 'Car Park', 'Calaba Town'),
('Shared', 1, 11, 2, 11, 8, '2026-11-04 11:30', 18.0, 205.00, 205.00, 'Completed', '2026-11-04 09:23', '2026-11-04 09:32', '2026-11-04 11:36', '2026-11-04 12:34', NULL, NULL, 1, 'Main Gate', 'Jui'),
('Private', 2, 1, 2, 6, 3, NULL, 3.0, 55.00, 55.00, 'Completed', '2026-11-05 21:50', '2026-11-05 21:54', '2026-11-05 22:05', '2026-11-05 22:27', NULL, NULL, 1, 'Car Park', 'Tower Hill'),
('Private', 2, 8, 2, 14, 11, NULL, 12.0, 145.00, 145.00, 'Completed', '2026-11-05 12:10', '2026-11-05 12:13', '2026-11-05 12:23', '2026-11-05 13:09', NULL, NULL, 1, 'Car Park', 'Wellington'),
('Private', 1, 11, 3, 7, 4, NULL, 18.0, 292.00, 292.00, 'Completed', '2026-11-06 08:00', '2026-11-06 08:07', '2026-11-06 08:18', '2026-11-06 09:15', NULL, NULL, 1, 'Main Gate', 'Jui'),
('Private', 2, 10, 2, 5, 2, NULL, 15.0, 175.00, 175.00, 'Completed', '2026-11-06 11:30', '2026-11-06 11:39', '2026-11-06 11:50', '2026-11-06 12:35', NULL, NULL, 1, 'Car Park', 'Calaba Town'),
('Shared', 1, 11, 2, 5, 2, '2026-11-06 11:30', 18.0, 205.00, 205.00, 'Completed', '2026-11-06 09:53', '2026-11-06 10:00', '2026-11-06 11:31', '2026-11-06 12:29', NULL, NULL, 1, 'Main Gate', 'Jui'),
('Private', 2, 3, 2, 11, 8, NULL, 6.0, 85.00, 85.00, 'Completed', '2026-11-07 07:50', '2026-11-07 07:57', '2026-11-07 08:09', '2026-11-07 08:32', NULL, NULL, 1, 'Car Park', 'Congo Cross'),
('Private', 2, 1, 2, 11, 8, NULL, 3.0, 55.00, 55.00, 'Completed', '2026-11-09 17:00', '2026-11-09 17:07', '2026-11-09 17:12', '2026-11-09 17:29', NULL, NULL, 1, 'Car Park', 'Tower Hill'),
('Private', 1, 5, 1, 10, 7, NULL, 8.0, 63.00, 63.00, 'Completed', '2026-11-09 16:40', '2026-11-09 16:47', '2026-11-09 16:56', '2026-11-09 17:32', NULL, NULL, 1, 'Main Gate', 'Kissy'),
('Shared', 1, 6, 1, 4, 1, '2026-11-09 14:30', 9.0, 69.00, 69.00, 'Completed', '2026-11-09 13:16', '2026-11-09 13:23', '2026-11-09 14:30', '2026-11-09 14:58', NULL, NULL, 1, 'Main Gate', 'Lumley'),
('Private', 2, 2, 1, 10, 7, NULL, 5.0, 45.00, 45.00, 'Completed', '2026-11-10 12:10', '2026-11-10 12:12', '2026-11-10 12:20', '2026-11-10 12:39', NULL, NULL, 1, 'Car Park', 'Murray Town'),
('Private', 2, 6, 2, 14, 11, NULL, 9.0, 115.00, 115.00, 'Completed', '2026-11-10 11:40', '2026-11-10 11:47', '2026-11-10 11:56', '2026-11-10 12:26', NULL, NULL, 1, 'Car Park', 'Lumley'),
('Private', 1, 4, 2, 11, 8, NULL, 7.0, 95.00, 95.00, 'Completed', '2026-11-11 11:10', '2026-11-11 11:13', '2026-11-11 11:25', '2026-11-11 11:55', NULL, NULL, 1, 'Main Gate', 'Hill Station'),
('Private', 1, 7, 3, 7, 4, NULL, 10.0, 180.00, 180.00, 'Completed', '2026-11-11 07:20', '2026-11-11 07:28', '2026-11-11 07:40', '2026-11-11 08:21', NULL, NULL, 1, 'Main Gate', 'Aberdeen'),
('Shared', 1, 11, 2, 11, 8, '2026-11-11 14:30', 18.0, 205.00, 205.00, 'Completed', '2026-11-11 13:11', '2026-11-11 13:19', '2026-11-11 14:30', '2026-11-11 15:20', NULL, NULL, 1, 'Main Gate', 'Jui'),
('Private', 2, 2, 2, 6, 3, NULL, 5.0, 75.00, 75.00, 'Completed', '2026-11-12 10:40', '2026-11-12 10:45', '2026-11-12 10:51', '2026-11-12 11:14', NULL, NULL, 1, 'Car Park', 'Murray Town'),
('Private', 1, 5, 2, 14, 11, NULL, 8.0, 105.00, 105.00, 'Completed', '2026-11-12 08:00', '2026-11-12 08:04', '2026-11-12 08:13', '2026-11-12 08:37', NULL, NULL, 1, 'Main Gate', 'Kissy'),
('Private', 1, 6, 1, 8, 5, NULL, 9.0, 69.00, 69.00, 'Completed', '2026-11-13 18:50', '2026-11-13 18:56', '2026-11-13 19:07', '2026-11-13 19:43', NULL, NULL, 1, 'Main Gate', 'Lumley'),
('Shared', 1, 10, 2, 11, 8, '2026-11-13 20:30', 15.0, 175.00, 175.00, 'Completed', '2026-11-13 18:28', '2026-11-13 18:31', '2026-11-13 20:30', '2026-11-13 21:12', NULL, NULL, 1, 'Main Gate', 'Calaba Town'),
('Private', 2, 11, 1, 4, 1, NULL, 18.0, 123.00, 123.00, 'Completed', '2026-11-14 07:10', '2026-11-14 07:20', '2026-11-14 07:27', '2026-11-14 08:25', NULL, NULL, 1, 'Car Park', 'Jui'),
('Private', 2, 9, 2, 9, 6, NULL, 16.0, 185.00, 185.00, 'Completed', '2026-11-16 18:20', '2026-11-16 18:24', '2026-11-16 18:34', '2026-11-16 19:30', NULL, NULL, 1, 'Car Park', 'Goderich'),
('Shared', 1, 8, 1, 4, 1, '2026-11-16 20:30', 12.0, 87.00, 87.00, 'Completed', '2026-11-16 17:41', '2026-11-16 17:48', '2026-11-16 20:35', '2026-11-16 21:20', NULL, NULL, 1, 'Main Gate', 'Wellington'),
('Private', 1, 3, 1, 8, 5, NULL, 6.0, 51.00, 51.00, 'Completed', '2026-11-17 19:30', '2026-11-17 19:40', '2026-11-17 19:46', '2026-11-17 20:06', NULL, NULL, 1, 'Main Gate', 'Congo Cross'),
('Private', 1, 9, 3, 12, 9, NULL, 16.0, 264.00, 264.00, 'Completed', '2026-11-17 15:00', '2026-11-17 15:07', '2026-11-17 15:19', '2026-11-17 16:08', NULL, NULL, 1, 'Main Gate', 'Goderich'),
('Private', 1, 2, 3, 7, 4, NULL, 5.0, 110.00, 110.00, 'Completed', '2026-11-18 18:10', '2026-11-18 18:15', '2026-11-18 18:24', '2026-11-18 18:42', NULL, NULL, 1, 'Main Gate', 'Murray Town'),
('Shared', 1, 6, 1, 4, 1, '2026-11-18 11:30', 9.0, 69.00, 69.00, 'Completed', '2026-11-18 09:19', '2026-11-18 09:22', '2026-11-18 11:31', '2026-11-18 12:06', NULL, NULL, 1, 'Main Gate', 'Lumley'),
('Private', 2, 11, 2, 9, 6, NULL, 18.0, 205.00, 205.00, 'Completed', '2026-11-19 18:10', '2026-11-19 18:16', '2026-11-19 18:20', '2026-11-19 19:21', NULL, NULL, 1, 'Car Park', 'Jui'),
('Private', 2, 8, 2, 11, 8, NULL, 12.0, 145.00, 145.00, 'Completed', '2026-11-20 09:30', '2026-11-20 09:32', '2026-11-20 09:41', '2026-11-20 10:20', NULL, NULL, 1, 'Car Park', 'Wellington'),
('Private', 1, 11, 3, 7, 4, NULL, 18.0, 292.00, 292.00, 'Completed', '2026-11-20 10:20', '2026-11-20 10:25', '2026-11-20 10:37', '2026-11-20 11:37', NULL, NULL, 1, 'Main Gate', 'Jui'),
('Shared', 1, 10, 2, 11, 8, '2026-11-20 14:30', 15.0, 175.00, 175.00, 'Completed', '2026-11-20 13:10', '2026-11-20 13:20', '2026-11-20 14:35', '2026-11-20 15:29', NULL, NULL, 1, 'Main Gate', 'Calaba Town'),
('Private', 1, 1, 1, 4, 1, NULL, 3.0, 33.00, 33.00, 'Completed', '2026-11-21 07:30', '2026-11-21 07:36', '2026-11-21 07:46', '2026-11-21 08:09', NULL, NULL, 1, 'Main Gate', 'Tower Hill'),
('Private', 1, 5, 1, 10, 7, NULL, 8.0, 63.00, 63.00, 'Completed', '2026-11-21 09:20', '2026-11-21 09:28', '2026-11-21 09:32', '2026-11-21 10:07', NULL, NULL, 1, 'Main Gate', 'Kissy'),
('Private', 2, 6, 2, 6, 3, NULL, 9.0, 115.00, 115.00, 'Completed', '2026-11-23 18:40', '2026-11-23 18:42', '2026-11-23 18:49', '2026-11-23 19:16', NULL, NULL, 1, 'Car Park', 'Lumley'),
('Private', 1, 2, 1, 10, 7, NULL, 5.0, 45.00, 45.00, 'Completed', '2026-11-23 07:10', '2026-11-23 07:17', '2026-11-23 07:25', '2026-11-23 07:42', NULL, NULL, 1, 'Main Gate', 'Murray Town'),
('Shared', 1, 6, 2, 11, 8, '2026-11-23 17:30', 9.0, 115.00, 115.00, 'Completed', '2026-11-23 15:27', '2026-11-23 15:31', '2026-11-23 17:36', '2026-11-23 18:11', NULL, NULL, 1, 'Main Gate', 'Lumley'),
('Private', 1, 11, 2, 11, 8, NULL, 18.0, 205.00, 205.00, 'Completed', '2026-11-24 12:40', '2026-11-24 12:48', '2026-11-24 12:57', '2026-11-24 13:47', NULL, NULL, 1, 'Main Gate', 'Jui'),
('Private', 1, 8, 3, 7, 4, NULL, 12.0, 208.00, NULL, 'Cancelled', '2026-11-24 17:30', '2026-11-24 17:38', NULL, NULL, '2026-11-24 17:49', 'Passenger did not show up at the pickup point', 1, 'Main Gate', 'Wellington'),
('Private', 1, 5, 2, 6, 3, NULL, 8.0, 105.00, 105.00, 'Completed', '2026-11-25 10:40', '2026-11-25 10:50', '2026-11-25 11:00', '2026-11-25 11:30', NULL, NULL, 1, 'Main Gate', 'Kissy'),
('Private', 1, 3, 1, 10, 7, NULL, 6.0, 51.00, 51.00, 'Completed', '2026-11-25 20:50', '2026-11-25 21:01', '2026-11-25 21:13', '2026-11-25 21:32', NULL, NULL, 1, 'Main Gate', 'Congo Cross'),
('Shared', 1, 10, 1, 4, 1, '2026-11-25 11:30', 15.0, 105.00, 105.00, 'Completed', '2026-11-25 08:39', '2026-11-25 08:48', '2026-11-25 11:31', '2026-11-25 12:20', NULL, NULL, 1, 'Main Gate', 'Calaba Town'),
('Private', 2, 5, 3, 12, 9, NULL, 8.0, 152.00, 152.00, 'Completed', '2026-11-26 17:00', '2026-11-26 17:11', '2026-11-26 17:23', '2026-11-26 17:59', NULL, NULL, 1, 'Car Park', 'Kissy'),
('Private', 1, 11, 1, 4, 1, NULL, 18.0, 123.00, 123.00, 'Completed', '2026-11-27 16:10', '2026-11-27 16:18', '2026-11-27 16:29', '2026-11-27 17:19', NULL, NULL, 1, 'Main Gate', 'Jui'),
('Private', 1, 6, 2, 6, 3, NULL, 9.0, 115.00, 115.00, 'Completed', '2026-11-27 13:40', '2026-11-27 13:49', '2026-11-27 13:54', '2026-11-27 14:21', NULL, NULL, 1, 'Main Gate', 'Lumley'),
('Shared', 1, 8, 2, 11, 8, '2026-11-27 14:30', 12.0, 145.00, 145.00, 'Completed', '2026-11-27 11:43', '2026-11-27 11:49', '2026-11-27 14:35', '2026-11-27 15:13', NULL, NULL, 1, 'Main Gate', 'Wellington'),
('Private', 2, 5, 1, 8, 5, NULL, 8.0, 63.00, 63.00, 'Completed', '2026-11-28 16:50', '2026-11-28 16:52', '2026-11-28 17:01', '2026-11-28 17:27', NULL, NULL, 1, 'Car Park', 'Kissy'),
('Private', 1, 10, 2, 9, 6, NULL, 15.0, 175.00, 175.00, 'Completed', '2026-11-28 21:00', '2026-11-28 21:10', '2026-11-28 21:19', '2026-11-28 22:01', NULL, NULL, 1, 'Main Gate', 'Calaba Town'),
('Private', 1, 4, 2, 6, 3, NULL, 7.0, 95.00, 95.00, 'Completed', '2026-11-30 09:30', '2026-11-30 09:32', '2026-11-30 09:42', '2026-11-30 10:11', NULL, NULL, 1, 'Main Gate', 'Hill Station'),
('Private', 1, 5, 2, 6, 3, NULL, 8.0, 105.00, 105.00, 'Completed', '2026-11-30 17:50', '2026-11-30 17:52', '2026-11-30 17:58', '2026-11-30 18:25', NULL, NULL, 1, 'Main Gate', 'Kissy'),
('Shared', 2, 8, 2, 11, 8, '2026-11-30 11:30', 12.0, 145.00, 145.00, 'Completed', '2026-11-30 09:12', '2026-11-30 09:14', '2026-11-30 11:33', '2026-11-30 12:09', NULL, NULL, 1, 'Car Park', 'Wellington'),
('Private', 1, 11, 1, 8, 5, NULL, 18.0, 123.00, 123.00, 'Completed', '2026-12-01 18:40', '2026-12-01 18:44', '2026-12-01 18:51', '2026-12-01 19:43', NULL, NULL, 1, 'Main Gate', 'Jui'),
('Private', 2, 11, 1, 10, 7, NULL, 18.0, 123.00, 123.00, 'Completed', '2026-12-02 20:10', '2026-12-02 20:19', '2026-12-02 20:25', '2026-12-02 21:15', NULL, NULL, 1, 'Car Park', 'Jui'),
('Shared', 2, 11, 2, 5, 2, '2026-12-02 20:30', 18.0, 205.00, 205.00, 'Completed', '2026-12-02 18:19', '2026-12-02 18:29', '2026-12-02 20:35', '2026-12-02 21:36', NULL, NULL, 1, 'Car Park', 'Jui'),
('Private', 1, 6, 2, 6, 3, NULL, 9.0, 115.00, 115.00, 'Completed', '2026-12-03 15:20', '2026-12-03 15:28', '2026-12-03 15:33', '2026-12-03 16:05', NULL, NULL, 1, 'Main Gate', 'Lumley');

-- Live rides: shared departures later today, a ride in progress, and requests waiting for a driver
INSERT INTO rides (ride_type, pickup_point_id, route_id, type_id, driver_id, vehicle_id, scheduled_for, distance_km, estimated_fare, final_fare, status, requested_at, accepted_at, started_at, completed_at, cancelled_at, cancel_reason, campus_id, pickup_location, dropoff_location) VALUES
('Shared', 2, 11, 2, 5, 2, (SELECT d::DATE + t FROM GENERATE_SERIES(CURRENT_DATE, CURRENT_DATE + 3, INTERVAL '1 day') AS d, (VALUES (TIME '11:30'), (TIME '14:30'), (TIME '17:30'), (TIME '20:30')) AS v(t) WHERE d::DATE + t > NOW() + INTERVAL '20 minutes' AND EXTRACT(ISODOW FROM d) <> 7 ORDER BY 1 OFFSET 0 LIMIT 1), 18.0, 205.00, NULL, 'Accepted', NOW() - INTERVAL '2 hours', NOW() - INTERVAL '100 minutes', NULL, NULL, NULL, NULL, 1, 'Car Park', 'Jui'),
('Shared', 1, 6, 1, NULL, NULL, (SELECT d::DATE + t FROM GENERATE_SERIES(CURRENT_DATE, CURRENT_DATE + 3, INTERVAL '1 day') AS d, (VALUES (TIME '11:30'), (TIME '14:30'), (TIME '17:30'), (TIME '20:30')) AS v(t) WHERE d::DATE + t > NOW() + INTERVAL '20 minutes' AND EXTRACT(ISODOW FROM d) <> 7 ORDER BY 1 OFFSET 1 LIMIT 1), 9.0, 69.00, NULL, 'Requested', NOW() - INTERVAL '45 minutes', NULL, NULL, NULL, NULL, NULL, 1, 'Main Gate', 'Lumley'),
('Shared', 2, 8, 2, 11, 8, (SELECT d::DATE + t FROM GENERATE_SERIES(CURRENT_DATE, CURRENT_DATE + 3, INTERVAL '1 day') AS d, (VALUES (TIME '11:30'), (TIME '14:30'), (TIME '17:30'), (TIME '20:30')) AS v(t) WHERE d::DATE + t > NOW() + INTERVAL '20 minutes' AND EXTRACT(ISODOW FROM d) <> 7 ORDER BY 1 OFFSET 2 LIMIT 1), 12.0, 145.00, NULL, 'Accepted', NOW() - INTERVAL '3 hours', NOW() - INTERVAL '170 minutes', NULL, NULL, NULL, NULL, 1, 'Car Park', 'Wellington'),
('Private', 1, 7, 3, 7, 4, NULL, 10.0, 180.00, NULL, 'In Progress', NOW() - INTERVAL '32 minutes', NOW() - INTERVAL '27 minutes', NOW() - INTERVAL '15 minutes', NULL, NULL, NULL, 1, 'Main Gate', 'Aberdeen'),
('Private', 2, 5, 1, 8, 5, NULL, 8.0, 63.00, NULL, 'Accepted', NOW() - INTERVAL '9 minutes', NOW() - INTERVAL '4 minutes', NULL, NULL, NULL, NULL, 1, 'Car Park', 'Kissy'),
('Private', 1, 3, 2, NULL, NULL, NULL, 6.0, 85.00, NULL, 'Requested', NOW() - INTERVAL '3 minutes', NULL, NULL, NULL, NULL, NULL, 1, 'Main Gate', 'Congo Cross');

-- Passengers on each ride and their share of the fare (a shared fare is divided by seats)
INSERT INTO ride_passengers (ride_id, passenger_id, seats, fare_share, booked_at) VALUES
(1, 23, 1, 33.00, '2026-11-02 08:40'),
(2, 18, 1, 205.00, '2026-11-02 18:30'),
(3, 28, 1, 38.33, '2026-11-02 16:39'),
(3, 19, 1, 38.33, '2026-11-02 16:42'),
(3, 24, 1, 38.33, '2026-11-02 16:41'),
(4, 17, 1, 75.00, '2026-11-03 20:20'),
(5, 19, 1, 125.00, '2026-11-03 17:40'),
(6, 18, 1, 105.00, '2026-11-04 13:20'),
(7, 27, 1, 68.33, '2026-11-04 09:23'),
(7, 28, 1, 68.33, '2026-11-04 09:28'),
(7, 24, 1, 68.33, '2026-11-04 09:27'),
(8, 15, 1, 55.00, '2026-11-05 21:50'),
(9, 20, 1, 145.00, '2026-11-05 12:10'),
(10, 15, 1, 292.00, '2026-11-06 08:00'),
(11, 26, 1, 175.00, '2026-11-06 11:30'),
(12, 17, 1, 68.33, '2026-11-06 09:53'),
(12, 19, 1, 68.33, '2026-11-06 10:03'),
(12, 24, 1, 68.33, '2026-11-06 10:01'),
(13, 22, 1, 85.00, '2026-11-07 07:50'),
(14, 27, 1, 55.00, '2026-11-09 17:00'),
(15, 19, 1, 63.00, '2026-11-09 16:40'),
(16, 19, 1, 34.50, '2026-11-09 13:16'),
(16, 15, 1, 34.50, '2026-11-09 13:23'),
(17, 25, 1, 45.00, '2026-11-10 12:10'),
(18, 15, 1, 115.00, '2026-11-10 11:40'),
(19, 18, 1, 95.00, '2026-11-11 11:10'),
(20, 22, 1, 180.00, '2026-11-11 07:20'),
(21, 17, 1, 68.33, '2026-11-11 13:11'),
(21, 20, 1, 68.33, '2026-11-11 13:25'),
(21, 21, 1, 68.33, '2026-11-11 13:25'),
(22, 22, 1, 75.00, '2026-11-12 10:40'),
(23, 16, 1, 105.00, '2026-11-12 08:00'),
(24, 27, 1, 69.00, '2026-11-13 18:50'),
(25, 17, 1, 87.50, '2026-11-13 18:28'),
(25, 19, 1, 87.50, '2026-11-13 18:35'),
(26, 19, 1, 123.00, '2026-11-14 07:10'),
(27, 16, 1, 185.00, '2026-11-16 18:20'),
(28, 16, 1, 43.50, '2026-11-16 17:41'),
(28, 17, 1, 43.50, '2026-11-16 17:47'),
(29, 25, 1, 51.00, '2026-11-17 19:30'),
(30, 28, 1, 264.00, '2026-11-17 15:00'),
(31, 23, 1, 110.00, '2026-11-18 18:10'),
(32, 28, 1, 34.50, '2026-11-18 09:19'),
(32, 15, 1, 34.50, '2026-11-18 09:25'),
(33, 19, 1, 205.00, '2026-11-19 18:10'),
(34, 21, 1, 145.00, '2026-11-20 09:30'),
(35, 28, 1, 292.00, '2026-11-20 10:20'),
(36, 28, 1, 58.33, '2026-11-20 13:10'),
(36, 26, 1, 58.33, '2026-11-20 13:13'),
(36, 20, 1, 58.33, '2026-11-20 13:14'),
(37, 26, 1, 33.00, '2026-11-21 07:30'),
(38, 20, 1, 63.00, '2026-11-21 09:20'),
(39, 20, 1, 115.00, '2026-11-23 18:40'),
(40, 15, 1, 45.00, '2026-11-23 07:10'),
(41, 17, 1, 57.50, '2026-11-23 15:27'),
(41, 19, 1, 57.50, '2026-11-23 15:28'),
(42, 26, 1, 205.00, '2026-11-24 12:40'),
(43, 27, 1, 208.00, '2026-11-24 17:30'),
(44, 17, 1, 105.00, '2026-11-25 10:40'),
(45, 18, 1, 51.00, '2026-11-25 20:50'),
(46, 27, 1, 52.50, '2026-11-25 08:39'),
(46, 18, 1, 52.50, '2026-11-25 08:43'),
(47, 19, 1, 152.00, '2026-11-26 17:00'),
(48, 26, 1, 123.00, '2026-11-27 16:10'),
(49, 20, 1, 115.00, '2026-11-27 13:40'),
(50, 22, 1, 48.33, '2026-11-27 11:43'),
(50, 21, 1, 48.33, '2026-11-27 11:58'),
(50, 24, 1, 48.33, '2026-11-27 12:13'),
(51, 16, 1, 63.00, '2026-11-28 16:50'),
(52, 28, 1, 175.00, '2026-11-28 21:00'),
(53, 21, 1, 95.00, '2026-11-30 09:30'),
(54, 20, 1, 105.00, '2026-11-30 17:50'),
(55, 25, 1, 48.33, '2026-11-30 09:12'),
(55, 19, 1, 48.33, '2026-11-30 09:19'),
(55, 26, 1, 48.33, '2026-11-30 09:34'),
(56, 20, 1, 123.00, '2026-12-01 18:40'),
(57, 18, 1, 123.00, '2026-12-02 20:10'),
(58, 20, 1, 102.50, '2026-12-02 18:19'),
(58, 26, 1, 102.50, '2026-12-02 18:32'),
(59, 25, 1, 115.00, '2026-12-03 15:20'),
(60, 15, 1, 102.50, NOW() - INTERVAL '2 hours'),
(60, 18, 1, 102.50, NOW() - INTERVAL '90 minutes'),
(61, 20, 1, 69.00, NOW() - INTERVAL '45 minutes'),
(62, 16, 1, 48.33, NOW() - INTERVAL '3 hours'),
(62, 21, 1, 48.33, NOW() - INTERVAL '2 hours'),
(62, 24, 1, 48.33, NOW() - INTERVAL '1 hour'),
(63, 25, 1, 180.00, NOW() - INTERVAL '32 minutes'),
(64, 22, 1, 63.00, NOW() - INTERVAL '9 minutes'),
(65, 17, 1, 85.00, NOW() - INTERVAL '3 minutes');

-- Payments for completed rides (cash during the pilot, mobile money for some)
INSERT INTO payments (ride_id, passenger_id, amount, method, paid_at) VALUES
(1, 23, 33.00, 'Cash', '2026-11-02 09:08'),
(3, 28, 38.33, 'Cash', '2026-11-02 17:56'),
(3, 19, 38.33, 'Cash', '2026-11-02 17:56'),
(3, 24, 38.33, 'Cash', '2026-11-02 17:56'),
(4, 17, 75.00, 'Orange Money', '2026-11-03 21:09'),
(5, 19, 125.00, 'Cash', '2026-11-03 18:24'),
(6, 18, 105.00, 'Cash', '2026-11-04 14:20'),
(7, 27, 68.33, 'Orange Money', '2026-11-04 12:34'),
(7, 28, 68.33, 'Cash', '2026-11-04 12:34'),
(7, 24, 68.33, 'Cash', '2026-11-04 12:34'),
(8, 15, 55.00, 'Cash', '2026-11-05 22:27'),
(9, 20, 145.00, 'Cash', '2026-11-05 13:09'),
(10, 15, 292.00, 'Cash', '2026-11-06 09:15'),
(11, 26, 175.00, 'Cash', '2026-11-06 12:35'),
(12, 17, 68.33, 'Cash', '2026-11-06 12:29'),
(12, 19, 68.33, 'Cash', '2026-11-06 12:29'),
(12, 24, 68.33, 'Cash', '2026-11-06 12:29'),
(13, 22, 85.00, 'Afrimoney', '2026-11-07 08:32'),
(14, 27, 55.00, 'Orange Money', '2026-11-09 17:29'),
(15, 19, 63.00, 'Cash', '2026-11-09 17:32'),
(16, 19, 34.50, 'Cash', '2026-11-09 14:58'),
(16, 15, 34.50, 'Cash', '2026-11-09 14:58'),
(17, 25, 45.00, 'Afrimoney', '2026-11-10 12:39'),
(18, 15, 115.00, 'Cash', '2026-11-10 12:26'),
(19, 18, 95.00, 'Cash', '2026-11-11 11:55'),
(20, 22, 180.00, 'Cash', '2026-11-11 08:21'),
(21, 17, 68.33, 'Cash', '2026-11-11 15:20'),
(21, 20, 68.33, 'Cash', '2026-11-11 15:20'),
(21, 21, 68.33, 'Cash', '2026-11-11 15:20'),
(22, 22, 75.00, 'Cash', '2026-11-12 11:14'),
(23, 16, 105.00, 'Cash', '2026-11-12 08:37'),
(24, 27, 69.00, 'Cash', '2026-11-13 19:43'),
(25, 17, 87.50, 'Orange Money', '2026-11-13 21:12'),
(25, 19, 87.50, 'Orange Money', '2026-11-13 21:12'),
(26, 19, 123.00, 'Cash', '2026-11-14 08:25'),
(27, 16, 185.00, 'Cash', '2026-11-16 19:30'),
(28, 16, 43.50, 'Cash', '2026-11-16 21:20'),
(28, 17, 43.50, 'Cash', '2026-11-16 21:20'),
(29, 25, 51.00, 'Cash', '2026-11-17 20:06'),
(30, 28, 264.00, 'Cash', '2026-11-17 16:08'),
(31, 23, 110.00, 'Cash', '2026-11-18 18:42'),
(32, 28, 34.50, 'Cash', '2026-11-18 12:06'),
(32, 15, 34.50, 'Cash', '2026-11-18 12:06'),
(33, 19, 205.00, 'Afrimoney', '2026-11-19 19:21'),
(34, 21, 145.00, 'Cash', '2026-11-20 10:20'),
(35, 28, 292.00, 'Cash', '2026-11-20 11:37'),
(36, 28, 58.33, 'Orange Money', '2026-11-20 15:29'),
(36, 26, 58.33, 'Cash', '2026-11-20 15:29'),
(36, 20, 58.33, 'Cash', '2026-11-20 15:29'),
(37, 26, 33.00, 'Cash', '2026-11-21 08:09'),
(38, 20, 63.00, 'Cash', '2026-11-21 10:07'),
(39, 20, 115.00, 'Cash', '2026-11-23 19:16'),
(40, 15, 45.00, 'Orange Money', '2026-11-23 07:42'),
(41, 17, 57.50, 'Orange Money', '2026-11-23 18:11'),
(41, 19, 57.50, 'Orange Money', '2026-11-23 18:11'),
(42, 26, 205.00, 'Afrimoney', '2026-11-24 13:47'),
(44, 17, 105.00, 'Cash', '2026-11-25 11:30'),
(45, 18, 51.00, 'Afrimoney', '2026-11-25 21:32'),
(46, 27, 52.50, 'Cash', '2026-11-25 12:20'),
(46, 18, 52.50, 'Cash', '2026-11-25 12:20'),
(47, 19, 152.00, 'Orange Money', '2026-11-26 17:59'),
(48, 26, 123.00, 'Cash', '2026-11-27 17:19'),
(49, 20, 115.00, 'Cash', '2026-11-27 14:21'),
(50, 22, 48.33, 'Cash', '2026-11-27 15:13'),
(50, 21, 48.33, 'Cash', '2026-11-27 15:13'),
(50, 24, 48.33, 'Orange Money', '2026-11-27 15:13'),
(51, 16, 63.00, 'Cash', '2026-11-28 17:27'),
(52, 28, 175.00, 'Cash', '2026-11-28 22:01'),
(53, 21, 95.00, 'Cash', '2026-11-30 10:11'),
(54, 20, 105.00, 'Cash', '2026-11-30 18:25'),
(55, 25, 48.33, 'Afrimoney', '2026-11-30 12:09'),
(55, 19, 48.33, 'Cash', '2026-11-30 12:09'),
(55, 26, 48.33, 'Cash', '2026-11-30 12:09'),
(56, 20, 123.00, 'Cash', '2026-12-01 19:43');

-- Ratings given by passengers
INSERT INTO ratings (ride_id, passenger_id, stars, comment, created_at) VALUES
(1, 23, 5, NULL, '2026-11-02 09:32'),
(3, 28, 5, NULL, '2026-11-02 18:57'),
(3, 24, 4, NULL, '2026-11-02 20:05'),
(4, 17, 4, 'A bit late but fine', '2026-11-04 01:04'),
(7, 27, 5, 'Arrived on time, thank you', '2026-11-04 14:29'),
(7, 28, 5, 'Arrived on time, thank you', '2026-11-04 16:31'),
(7, 24, 5, NULL, '2026-11-04 16:12'),
(10, 15, 5, NULL, '2026-11-06 09:51'),
(11, 26, 5, 'Arrived on time, thank you', '2026-11-06 15:35'),
(12, 17, 4, NULL, '2026-11-06 14:11'),
(12, 19, 5, 'Great service after night class', '2026-11-06 14:37'),
(12, 24, 4, 'Good ride', '2026-11-06 12:44'),
(14, 27, 4, NULL, '2026-11-09 20:52'),
(16, 19, 3, NULL, '2026-11-09 17:36'),
(17, 25, 5, 'Arrived on time, thank you', '2026-11-10 12:51'),
(18, 15, 2, 'Driver was rushing in traffic', '2026-11-10 13:29'),
(19, 18, 4, NULL, '2026-11-11 14:33'),
(21, 20, 5, 'Arrived on time, thank you', '2026-11-11 19:07'),
(21, 21, 5, NULL, '2026-11-11 18:52'),
(23, 16, 2, 'Overtook dangerously', '2026-11-12 10:15'),
(25, 17, 5, 'Safe driving', '2026-11-13 23:26'),
(25, 19, 5, 'Great service after night class', '2026-11-13 23:36'),
(26, 19, 5, NULL, '2026-11-14 08:44'),
(27, 16, 3, NULL, '2026-11-16 19:36'),
(28, 17, 4, NULL, '2026-11-16 23:04'),
(29, 25, 5, 'Very polite driver and quick pickup', '2026-11-17 21:10'),
(30, 28, 4, NULL, '2026-11-17 16:50'),
(31, 23, 4, 'A bit late but fine', '2026-11-18 21:06'),
(32, 15, 3, NULL, '2026-11-18 13:55'),
(33, 19, 5, 'Clean vehicle, smooth ride', '2026-11-19 20:53'),
(34, 21, 4, NULL, '2026-11-20 12:24'),
(35, 28, 4, 'A bit late but fine', '2026-11-20 14:00'),
(36, 28, 4, 'Good ride', '2026-11-20 15:45'),
(36, 26, 5, 'Great service after night class', '2026-11-20 18:43'),
(36, 20, 4, 'Driver was friendly', '2026-11-20 15:55'),
(37, 26, 5, 'Safe driving', '2026-11-21 08:31'),
(38, 20, 5, 'Very polite driver and quick pickup', '2026-11-21 12:06'),
(40, 15, 4, 'A bit late but fine', '2026-11-23 09:14'),
(41, 17, 4, NULL, '2026-11-23 20:14'),
(42, 26, 4, NULL, '2026-11-24 16:47'),
(45, 18, 5, 'Arrived on time, thank you', '2026-11-25 23:36'),
(46, 18, 4, 'A bit late but fine', '2026-11-25 13:52'),
(50, 22, 3, 'Driver was friendly', '2026-11-27 19:03'),
(50, 21, 5, 'Clean vehicle, smooth ride', '2026-11-27 15:42'),
(50, 24, 5, NULL, '2026-11-27 17:53'),
(53, 21, 3, NULL, '2026-11-30 13:26'),
(54, 20, 5, 'Clean vehicle, smooth ride', '2026-11-30 21:20'),
(55, 25, 4, NULL, '2026-11-30 14:15'),
(56, 20, 4, 'Driver was friendly', '2026-12-01 20:25'),
(57, 18, 4, 'A bit late but fine', '2026-12-03 00:21'),
(58, 20, 5, 'Safe driving', '2026-12-02 22:58'),
(58, 26, 5, 'Clean vehicle, smooth ride', '2026-12-02 23:34'),
(59, 25, 5, 'Safe driving', '2026-12-03 19:46');

-- Ride earnings: how the fare of every completed ride was divided under its vehicle's supply model
INSERT INTO ride_earnings (ride_id, model_name, gross_fare, driver_amount, owner_amount, company_amount, recorded_at)
SELECT r.ride_id, v.supply_model, r.final_fare,
       ROUND(r.final_fare * m.driver_pct / 100, 2),
       ROUND(r.final_fare * m.owner_pct  / 100, 2),
       r.final_fare - ROUND(r.final_fare * m.driver_pct / 100, 2) - ROUND(r.final_fare * m.owner_pct / 100, 2),
       r.completed_at
FROM rides r
JOIN vehicles v       ON r.vehicle_id = v.vehicle_id
JOIN revenue_models m ON v.supply_model = m.model_name
WHERE r.status = 'Completed';

-- Weekly commission settlements for independent drivers (5% commission on cash rides).
-- Weeks before 23 November are settled by Orange Money; later weeks are still pending.
INSERT INTO commission_settlements (driver_id, week_start, week_end, amount_due, amount_paid, method, reference, status, settled_at)
SELECT r.driver_id,
       DATE_TRUNC('week', r.completed_at)::DATE,
       DATE_TRUNC('week', r.completed_at)::DATE + 6,
       SUM(e.company_amount),
       CASE WHEN DATE_TRUNC('week', r.completed_at) < '2026-11-23' THEN SUM(e.company_amount) ELSE 0 END,
       CASE WHEN DATE_TRUNC('week', r.completed_at) < '2026-11-23' THEN 'Orange Money' END,
       CASE WHEN DATE_TRUNC('week', r.completed_at) < '2026-11-23'
            THEN 'OM' || TO_CHAR(DATE_TRUNC('week', r.completed_at), 'YYMMDD') || r.driver_id END,
       CASE WHEN DATE_TRUNC('week', r.completed_at) < '2026-11-23' THEN 'Settled' ELSE 'Pending' END,
       CASE WHEN DATE_TRUNC('week', r.completed_at) < '2026-11-23'
            THEN DATE_TRUNC('week', r.completed_at) + INTERVAL '7 days 10 hours' END
FROM rides r
JOIN ride_earnings e ON r.ride_id = e.ride_id
WHERE e.model_name = 'Independent'
GROUP BY r.driver_id, DATE_TRUNC('week', r.completed_at);

-- Complaints
INSERT INTO complaints (ride_id, passenger_id, category, description, status, resolution, handled_by, created_at, resolved_at) VALUES
(5, 19, 'Safety', 'Driver was speeding and overtaking on Wilkinson Road at night.', 'Resolved', 'Investigated with the driver and other passengers; driver suspended pending retraining.', 2, '2026-11-05 21:40', '2026-11-08 15:00'),
(9, 20, 'Safety', 'Driver used his phone while driving and ignored my request to slow down.', 'Resolved', 'Second safety complaint confirmed; account suspended.', 2, '2026-11-12 18:10', '2026-11-13 10:30'),
(8, 15, 'Fare', 'I was asked to pay more than the fare shown in the app.', 'Resolved', 'Driver reminded that only the app fare may be charged; difference refunded.', 2, '2026-11-10 13:00', '2026-11-11 09:00'),
(26, 19, 'Lost Item', 'I left my phone charger in the taxi.', 'Resolved', 'Driver returned the charger to the Main Gate pickup point.', 2, '2026-11-19 20:15', '2026-11-20 08:30'),
(54, 20, 'Driver Conduct', 'Driver refused to stop at the agreed drop-off point.', 'Investigating', NULL, 2, '2026-12-01 17:45', NULL),
(57, 18, 'Vehicle Condition', 'Back door of the kekeh does not close properly.', 'Open', NULL, NULL, '2026-12-02 12:50', NULL),
(NULL, 19, 'App Problem', 'The fare estimate did not load when I had weak mobile data.', 'Open', NULL, NULL, '2026-12-03 08:20', NULL);

-- Running costs of partnership and company-owned vehicles
INSERT INTO vehicle_expenses (vehicle_id, expense_date, category, amount, notes) VALUES
(6, '2026-11-02', 'Fuel', 423.00, 'Weekly fuel'),
(6, '2026-11-09', 'Fuel', 452.00, 'Weekly fuel'),
(6, '2026-11-16', 'Fuel', 441.00, 'Weekly fuel'),
(6, '2026-11-23', 'Fuel', 448.00, 'Weekly fuel'),
(6, '2026-11-30', 'Fuel', 401.00, 'Weekly fuel'),
(6, '2026-11-30', 'Driver Pay', 2500.00, 'November salary'),
(6, '2026-11-14', 'Maintenance', 300.00, 'Oil change and service'),
(7, '2026-11-02', 'Fuel', 182.00, 'Weekly fuel'),
(7, '2026-11-09', 'Fuel', 176.00, 'Weekly fuel'),
(7, '2026-11-16', 'Fuel', 167.00, 'Weekly fuel'),
(7, '2026-11-23', 'Fuel', 173.00, 'Weekly fuel'),
(7, '2026-11-30', 'Fuel', 173.00, 'Weekly fuel'),
(7, '2026-11-30', 'Driver Pay', 1800.00, 'November salary'),
(7, '2026-11-14', 'Maintenance', 150.00, 'Oil change and service'),
(8, '2026-11-02', 'Fuel', 421.00, 'Weekly fuel'),
(8, '2026-11-09', 'Fuel', 450.00, 'Weekly fuel'),
(8, '2026-11-16', 'Fuel', 431.00, 'Weekly fuel'),
(8, '2026-11-23', 'Fuel', 450.00, 'Weekly fuel'),
(8, '2026-11-30', 'Fuel', 447.00, 'Weekly fuel'),
(8, '2026-11-30', 'Driver Pay', 2500.00, 'November salary'),
(8, '2026-11-14', 'Maintenance', 150.00, 'Oil change and service'),
(8, '2026-11-03', 'Insurance', 350.00, 'Monthly insurance'),
(9, '2026-11-02', 'Fuel', 499.00, 'Weekly fuel'),
(9, '2026-11-09', 'Fuel', 516.00, 'Weekly fuel'),
(9, '2026-11-16', 'Fuel', 553.00, 'Weekly fuel'),
(9, '2026-11-23', 'Fuel', 514.00, 'Weekly fuel'),
(9, '2026-11-30', 'Fuel', 501.00, 'Weekly fuel'),
(9, '2026-11-30', 'Driver Pay', 2700.00, 'November salary'),
(9, '2026-11-14', 'Maintenance', 220.00, 'Oil change and service'),
(9, '2026-11-03', 'Insurance', 420.00, 'Monthly insurance'),
(8, '2026-11-21', 'Repairs', 640.00, 'Brake pads replaced');


/* =====================================================================
   PART 4 - UPDATE STATEMENTS
   ===================================================================== */

-- 4.1 Work out every driver's average rating and number of ratings
--     (a rating belongs to a ride, and the ride gives the driver)
UPDATE drivers d
SET rating_avg   = s.avg_stars,
    rating_count = s.n
FROM (
    SELECT r.driver_id, ROUND(AVG(rt.stars), 2) AS avg_stars, COUNT(*) AS n
    FROM ratings rt
    JOIN rides r ON rt.ride_id = r.ride_id
    GROUP BY r.driver_id
) s
WHERE d.driver_id = s.driver_id;

-- 4.2 A suspended driver's user account is also suspended
UPDATE users u
SET account_status = 'Suspended'
FROM drivers d
WHERE u.user_id = d.driver_id
  AND d.approval_status = 'Suspended';

-- 4.3 A passenger changed phone number
UPDATE users
SET phone = '078300199'
WHERE full_name = 'Fatu Kanneh';

-- 4.4 A taxi's insurance was renewed for another year
UPDATE vehicles
SET insurance_expiry = '2027-12-31'
WHERE registration_no = 'AKT 765';

-- 4.5 The coordinator takes the open app complaint and starts investigating
UPDATE complaints
SET status = 'Investigating',
    handled_by = (SELECT user_id FROM users WHERE full_name = 'Mariama Sesay')
WHERE category = 'App Problem' AND status = 'Open';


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


/* =====================================================================
   PART 8 - VIEWS
   ===================================================================== */

-- 8.1 Every ride with its campus, pickup, destination, vehicle, driver and passengers
CREATE OR REPLACE VIEW v_ride_details AS
SELECT r.ride_id, r.ride_code, r.ride_type, r.status, c.campus_code, r.pickup_location AS pickup,
       r.dropoff_location AS destination, r.distance_km, vt.type_name AS vehicle_type,
       v.registration_no, du.full_name AS driver_name, du.phone AS driver_phone, d.rating_avg AS driver_rating,
       r.scheduled_for, fn_departure_slot(r.scheduled_for) AS departure_slot,
       r.estimated_fare, r.final_fare, fn_seats_booked(r.ride_id) AS seats_booked,
       (SELECT STRING_AGG(u.full_name, ', ' ORDER BY u.full_name)
          FROM ride_passengers rp JOIN users u ON rp.passenger_id = u.user_id
         WHERE rp.ride_id = r.ride_id) AS passengers,
       r.requested_at, r.accepted_at, r.started_at, r.completed_at, r.cancelled_at, r.cancel_reason,
       ROUND(EXTRACT(EPOCH FROM (r.accepted_at - r.requested_at)) / 60, 1) AS wait_minutes,
       r.driver_id, r.vehicle_id, r.type_id, r.campus_id, r.pickup_point_id, r.route_id
FROM rides r
JOIN campuses c        ON r.campus_id = c.campus_id
JOIN vehicle_types vt  ON r.type_id = vt.type_id
LEFT JOIN vehicles v   ON r.vehicle_id = v.vehicle_id
LEFT JOIN drivers d    ON r.driver_id = d.driver_id
LEFT JOIN users du     ON r.driver_id = du.user_id;

-- 8.2 Drivers who can receive a booking right now (used for matching)
CREATE OR REPLACE VIEW v_available_drivers AS
SELECT d.driver_id, u.full_name, u.phone, u.campus_id, d.rating_avg, d.rating_count,
       v.vehicle_id, v.registration_no, v.type_id, vt.type_name, vt.max_passengers, v.supply_model
FROM drivers d
JOIN users u               ON d.driver_id = u.user_id
JOIN driver_assignments da ON d.driver_id = da.driver_id AND da.end_date IS NULL
JOIN vehicles v            ON da.vehicle_id = v.vehicle_id
JOIN vehicle_types vt      ON v.type_id = vt.type_id
WHERE d.approval_status = 'Approved'
  AND d.is_online
  AND u.account_status = 'Active'
  AND v.approval_status = 'Approved'
  AND v.insurance_expiry  >= CURRENT_DATE
  AND v.roadworthy_expiry >= CURRENT_DATE
  AND NOT EXISTS (                       -- not busy with a ride that is happening now
      SELECT 1 FROM rides r
      WHERE r.driver_id = d.driver_id
        AND (r.status = 'In Progress'
             OR (r.status = 'Accepted'
                 AND (r.scheduled_for IS NULL OR r.scheduled_for <= NOW() + INTERVAL '30 minutes'))));

-- 8.3 The departure board: shared 'board and go' rides leaving campus soon
CREATE OR REPLACE VIEW v_departure_board AS
SELECT r.ride_id, r.ride_code, r.scheduled_for, fn_departure_slot(r.scheduled_for) AS slot,
       c.campus_code, r.pickup_location AS pickup, r.dropoff_location AS destination, vt.type_name AS vehicle_type,
       COALESCE(v.registration_no, '-') AS registration_no, COALESCE(du.full_name, 'Finding a driver') AS driver_name,
       fn_seats_booked(r.ride_id) AS seats_booked, vt.max_passengers AS capacity,
       r.estimated_fare AS total_fare,
       ROUND(r.estimated_fare / GREATEST(fn_seats_booked(r.ride_id), 1), 2) AS share_now,
       ROUND(r.estimated_fare / vt.max_passengers, 2) AS share_if_full,
       CASE WHEN r.status = 'In Progress' THEN 'Departed'
            WHEN r.status = 'Accepted' AND r.scheduled_for <= NOW() + INTERVAL '30 minutes' THEN 'Boarding'
            WHEN r.status = 'Accepted' THEN 'Driver confirmed'
            ELSE 'Finding a driver' END AS board_status,
       r.status
FROM rides r
JOIN campuses c       ON r.campus_id = c.campus_id
JOIN vehicle_types vt ON r.type_id = vt.type_id
LEFT JOIN vehicles v  ON r.vehicle_id = v.vehicle_id
LEFT JOIN users du    ON r.driver_id = du.user_id
WHERE r.ride_type = 'Shared'
  AND r.status IN ('Requested', 'Accepted', 'In Progress')
  AND r.scheduled_for >= NOW() - INTERVAL '1 hour';

-- 8.4 Commission owed by each independent driver (5% of rides minus what was settled)
CREATE OR REPLACE VIEW v_commission_owed AS
SELECT d.driver_id, u.full_name, u.phone,
       COALESCE(e.commission, 0)                              AS total_commission,
       COALESCE(s.paid, 0)                                    AS total_settled,
       COALESCE(e.commission, 0) - COALESCE(s.paid, 0)        AS balance_owed
FROM drivers d
JOIN users u ON d.driver_id = u.user_id
LEFT JOIN (SELECT r.driver_id, SUM(re.company_amount) AS commission
           FROM ride_earnings re JOIN rides r ON re.ride_id = r.ride_id
           WHERE re.model_name = 'Independent' GROUP BY r.driver_id) e ON e.driver_id = d.driver_id
LEFT JOIN (SELECT driver_id, SUM(amount_paid) AS paid
           FROM commission_settlements GROUP BY driver_id) s ON s.driver_id = d.driver_id
WHERE d.employment_type = 'Independent';

-- 8.5 Driver performance (report section 8: ratings, completed requests, complaints, earnings)
CREATE OR REPLACE VIEW v_driver_performance AS
SELECT d.driver_id, u.full_name, u.phone, d.employment_type, d.approval_status, d.is_online,
       v.registration_no, vt.type_name AS vehicle_type, v.supply_model,
       d.rating_avg, d.rating_count,
       COUNT(r.ride_id) FILTER (WHERE r.status = 'Completed')                            AS completed_rides,
       COUNT(r.ride_id) FILTER (WHERE r.status = 'Cancelled')                            AS cancelled_rides,
       COALESCE(SUM(re.gross_fare), 0)                                                   AS fares_collected,
       COALESCE(SUM(re.driver_amount), 0)                                                AS driver_earnings,
       (SELECT COUNT(*) FROM complaints cp JOIN rides r2 ON cp.ride_id = r2.ride_id
         WHERE r2.driver_id = d.driver_id)                                               AS complaints,
       COALESCE((SELECT balance_owed FROM v_commission_owed co WHERE co.driver_id = d.driver_id), 0) AS commission_owed
FROM drivers d
JOIN users u                    ON d.driver_id = u.user_id
LEFT JOIN driver_assignments da ON d.driver_id = da.driver_id AND da.end_date IS NULL
LEFT JOIN vehicles v            ON da.vehicle_id = v.vehicle_id
LEFT JOIN vehicle_types vt      ON v.type_id = vt.type_id
LEFT JOIN rides r               ON r.driver_id = d.driver_id
LEFT JOIN ride_earnings re      ON re.ride_id = r.ride_id
GROUP BY d.driver_id, u.full_name, u.phone, d.employment_type, d.approval_status, d.is_online,
         v.registration_no, vt.type_name, v.supply_model, d.rating_avg, d.rating_count;

-- 8.6 Monthly income and costs of each partnership and company-owned vehicle
CREATE OR REPLACE VIEW v_vehicle_monthly_profit AS
WITH income AS (
    SELECT r.vehicle_id, DATE_TRUNC('month', r.completed_at)::DATE AS month,
           COUNT(*) AS rides, SUM(re.gross_fare) AS gross_fare,
           SUM(re.owner_amount) AS owner_share, SUM(re.company_amount) AS kampuskar_share
    FROM ride_earnings re JOIN rides r ON re.ride_id = r.ride_id
    GROUP BY r.vehicle_id, DATE_TRUNC('month', r.completed_at)
), costs AS (
    SELECT vehicle_id, DATE_TRUNC('month', expense_date)::DATE AS month, SUM(amount) AS expenses
    FROM vehicle_expenses GROUP BY vehicle_id, DATE_TRUNC('month', expense_date)
)
SELECT v.registration_no, vt.type_name, v.supply_model, COALESCE(i.month, c.month) AS month,
       COALESCE(i.rides, 0) AS rides, COALESCE(i.gross_fare, 0) AS gross_fare,
       COALESCE(i.owner_share, 0) AS owner_share, COALESCE(i.kampuskar_share, 0) AS kampuskar_share,
       COALESCE(c.expenses, 0) AS expenses,
       COALESCE(i.kampuskar_share, 0) - COALESCE(c.expenses, 0) AS profit
FROM vehicles v
JOIN vehicle_types vt ON v.type_id = vt.type_id
JOIN income i ON i.vehicle_id = v.vehicle_id
FULL JOIN costs c ON c.vehicle_id = i.vehicle_id AND c.month = i.month
WHERE v.supply_model IN ('Partnership', 'Company');

-- 8.7 Revenue by supply model and month (the three models tracked separately)
CREATE OR REPLACE VIEW v_revenue_by_model AS
SELECT DATE_TRUNC('month', r.completed_at)::DATE AS month, re.model_name,
       COUNT(*) AS rides, SUM(re.gross_fare) AS gross_fare, SUM(re.driver_amount) AS to_drivers,
       SUM(re.owner_amount) AS to_owners, SUM(re.company_amount) AS to_kampuskar
FROM ride_earnings re
JOIN rides r ON re.ride_id = r.ride_id
GROUP BY DATE_TRUNC('month', r.completed_at), re.model_name;

-- 8.8 Drivers and vehicles waiting for an administrator's check
CREATE OR REPLACE VIEW v_pending_approvals AS
SELECT 'Driver' AS item, d.driver_id AS item_id, u.full_name AS name, d.licence_no AS document,
       u.created_at::DATE AS submitted
FROM drivers d JOIN users u ON d.driver_id = u.user_id
WHERE d.approval_status = 'Pending'
UNION ALL
SELECT 'Vehicle', v.vehicle_id, v.registration_no || ' (' || vt.type_name || ', ' || v.supply_model || ')',
       'Insurance to ' || TO_CHAR(v.insurance_expiry, 'DD Mon YYYY'), NULL
FROM vehicles v JOIN vehicle_types vt ON v.type_id = vt.type_id
WHERE v.approval_status = 'Pending';


/* =====================================================================
   PART 9 - INDEXES
   Primary keys and UNIQUE columns are indexed automatically.
   These extra indexes speed up the searches the app runs most often.
   ===================================================================== */
CREATE INDEX idx_rides_status           ON rides (status);
CREATE INDEX idx_rides_driver           ON rides (driver_id, status);
CREATE INDEX idx_rides_requested_at     ON rides (requested_at DESC);
CREATE INDEX idx_rides_shared_departure ON rides (campus_id, type_id, scheduled_for) WHERE ride_type = 'Shared';
CREATE INDEX idx_ride_passengers_pass   ON ride_passengers (passenger_id);
CREATE INDEX idx_complaints_status      ON complaints (status);
CREATE INDEX idx_expenses_vehicle_date  ON vehicle_expenses (vehicle_id, expense_date);
CREATE INDEX idx_drivers_online         ON drivers (rating_avg DESC) WHERE is_online AND approval_status = 'Approved';
CREATE INDEX idx_sms_status             ON sms_outbox (status);

-- A driver can drive only one vehicle at a time, and a vehicle can have only one driver at a time
CREATE UNIQUE INDEX ux_assignment_active_driver  ON driver_assignments (driver_id)  WHERE end_date IS NULL;
CREATE UNIQUE INDEX ux_assignment_active_vehicle ON driver_assignments (vehicle_id) WHERE end_date IS NULL;

-- Show how PostgreSQL uses an index to find live rides by status.
-- With few rows PostgreSQL prefers to read the whole table (Seq Scan),
-- so sequential scans are switched off for a moment to show the index being used.
SET enable_seqscan = OFF;
EXPLAIN SELECT ride_code, status FROM rides WHERE status = 'Requested';
SET enable_seqscan = ON;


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
