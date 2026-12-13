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
