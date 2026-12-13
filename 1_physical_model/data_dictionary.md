# Data dictionary - kampuskar_db

23 tables. Key: PK primary key, FK foreign key (table referenced), UQ unique, NN not null.

## campuses

Universities served, with roll-out phase (1-4) and status (Pilot, Active, Planned).

| Column | Type | Keys | Null |
|---|---|---|---|
| campus_id | integer | PK | NN |
| campus_code | varchar(8) | UQ | NN |
| campus_name | varchar(80) | UQ | NN |
| city | varchar(30) |  | NN |
| status | varchar(10) |  | NN |
| launch_phase | smallint |  | NN |

## pickup_points

Saved pickup and standby points: the gate of every campus, and Limkokwing's car park.

| Column | Type | Keys | Null |
|---|---|---|---|
| point_id | integer | PK | NN |
| campus_id | integer | FK -> campuses UQ | NN |
| point_name | varchar(60) | UQ | NN |
| description | varchar(150) |  |  |
| is_standby | boolean |  | NN |

## zones

Saved destination areas (Jui, Lumley, Calaba Town, Bo Town Centre...).

| Column | Type | Keys | Null |
|---|---|---|---|
| zone_id | integer | PK | NN |
| zone_name | varchar(40) | UQ | NN |
| city | varchar(30) |  | NN |

## routes

Saved distance in km between a campus and a zone (used in either direction).

| Column | Type | Keys | Null |
|---|---|---|---|
| route_id | integer | PK | NN |
| campus_id | integer | FK -> campuses UQ | NN |
| zone_id | integer | FK -> zones UQ | NN |
| distance_km | numeric(5,1) |  | NN |

## places

Map position (latitude and longitude) of every address looked up on OpenStreetMap, saved so it is found at once next time; positions must be inside Sierra Leone.

| Column | Type | Keys | Null |
|---|---|---|---|
| place_id | integer | PK | NN |
| place_key | varchar(160) | UQ | NN |
| display_name | varchar(300) |  | NN |
| latitude | numeric(9,6) |  | NN |
| longitude | numeric(9,6) |  | NN |
| source | varchar(20) |  | NN |
| looked_up_at | timestamp |  | NN |

## users

Every person who signs in (supertype): passengers, drivers, coordinators and administrators.

| Column | Type | Keys | Null |
|---|---|---|---|
| user_id | integer | PK | NN |
| full_name | varchar(80) |  | NN |
| phone | varchar(9) | UQ | NN |
| email | varchar(80) | UQ |  |
| password_hash | character(64) |  | NN |
| role | varchar(12) |  | NN |
| campus_id | integer | FK -> campuses |  |
| account_status | varchar(10) |  | NN |
| created_at | timestamp |  | NN |

## passengers

Passenger details (subtype of users).

| Column | Type | Keys | Null |
|---|---|---|---|
| passenger_id | integer | PK FK -> users | NN |
| university_id | varchar(20) | UQ |  |
| category | varchar(10) |  | NN |

## drivers

Driver licence, approval status, online status and rating (subtype of users).

| Column | Type | Keys | Null |
|---|---|---|---|
| driver_id | integer | PK FK -> users | NN |
| licence_no | varchar(20) | UQ | NN |
| licence_expiry | date |  | NN |
| employment_type | varchar(12) |  | NN |
| approval_status | varchar(10) |  | NN |
| approved_by | integer | FK -> users |  |
| approved_at | timestamp |  |  |
| is_online | boolean |  | NN |
| rating_avg | numeric(3,2) |  | NN |
| rating_count | integer |  | NN |

## vehicle_owners

Owners who give vehicles to KampusKar under the partnership model.

| Column | Type | Keys | Null |
|---|---|---|---|
| owner_id | integer | PK | NN |
| full_name | varchar(80) |  | NN |
| phone | varchar(9) | UQ | NN |
| agreement_ref | varchar(20) | UQ | NN |
| agreement_date | date |  | NN |

## vehicle_types

Kekeh, Taxi, Private Car with base fare, rate per km, minimum fare and seat limit.

| Column | Type | Keys | Null |
|---|---|---|---|
| type_id | integer | PK | NN |
| type_name | varchar(20) | UQ | NN |
| base_fare | numeric(8,2) |  | NN |
| per_km_rate | numeric(8,2) |  | NN |
| minimum_fare | numeric(8,2) |  | NN |
| max_passengers | smallint |  | NN |

## revenue_models

The three supply models and their percentage split (must add up to 100).

| Column | Type | Keys | Null |
|---|---|---|---|
| model_name | varchar(15) | PK | NN |
| description | varchar(120) |  | NN |
| driver_pct | numeric(5,2) |  | NN |
| owner_pct | numeric(5,2) |  | NN |
| company_pct | numeric(5,2) |  | NN |

## vehicles

Each vehicle, its type, supply model, owner and document expiry dates.

| Column | Type | Keys | Null |
|---|---|---|---|
| vehicle_id | integer | PK | NN |
| registration_no | varchar(12) | UQ | NN |
| type_id | integer | FK -> vehicle_types | NN |
| make_model | varchar(40) |  | NN |
| colour | varchar(20) |  | NN |
| supply_model | varchar(15) | FK -> revenue_models | NN |
| owner_id | integer | FK -> vehicle_owners |  |
| roadworthy_expiry | date |  | NN |
| insurance_expiry | date |  | NN |
| approval_status | varchar(10) |  | NN |

## driver_assignments

Which driver drives which vehicle and when (history kept; one current assignment each).

| Column | Type | Keys | Null |
|---|---|---|---|
| assignment_id | integer | PK | NN |
| driver_id | integer | FK -> drivers | NN |
| vehicle_id | integer | FK -> vehicles | NN |
| start_date | date |  | NN |
| end_date | date |  |  |

## vehicle_expenses

Running costs of partnership and company vehicles.

| Column | Type | Keys | Null |
|---|---|---|---|
| expense_id | integer | PK | NN |
| vehicle_id | integer | FK -> vehicles | NN |
| expense_date | date |  | NN |
| category | varchar(15) |  | NN |
| amount | numeric(10,2) |  | NN |
| notes | varchar(120) |  |  |

## rides

Each private or shared ride: the campus whose drivers serve it, the pickup and drop-off places as typed (linked to a saved pickup point and route when they match one), vehicle type, driver, status and the time of each stage.

| Column | Type | Keys | Null |
|---|---|---|---|
| ride_id | integer | PK | NN |
| ride_code | varchar(8) | UQ | NN |
| ride_type | varchar(8) |  | NN |
| campus_id | integer | FK -> campuses | NN |
| pickup_location | varchar(120) |  | NN |
| dropoff_location | varchar(120) |  | NN |
| pickup_point_id | integer | FK -> pickup_points |  |
| route_id | integer | FK -> routes |  |
| type_id | integer | FK -> vehicle_types | NN |
| driver_id | integer | FK -> drivers |  |
| vehicle_id | integer | FK -> vehicles |  |
| scheduled_for | timestamp |  |  |
| distance_km | numeric(5,1) |  | NN |
| estimated_fare | numeric(8,2) |  | NN |
| final_fare | numeric(8,2) |  |  |
| status | varchar(12) |  | NN |
| requested_at | timestamp |  | NN |
| accepted_at | timestamp |  |  |
| started_at | timestamp |  |  |
| completed_at | timestamp |  |  |
| cancelled_at | timestamp |  |  |
| cancel_reason | varchar(150) |  |  |

## ride_passengers

Passengers on a ride, seats booked and each passenger's fare share.

| Column | Type | Keys | Null |
|---|---|---|---|
| ride_id | integer | PK FK -> rides | NN |
| passenger_id | integer | PK FK -> passengers | NN |
| seats | smallint |  | NN |
| fare_share | numeric(8,2) |  | NN |
| booked_at | timestamp |  | NN |

## payments

Money received from a passenger for a ride.

| Column | Type | Keys | Null |
|---|---|---|---|
| payment_id | integer | PK | NN |
| ride_id | integer | FK -> ride_passengers UQ | NN |
| passenger_id | integer | FK -> ride_passengers UQ | NN |
| amount | numeric(8,2) |  | NN |
| method | varchar(15) |  | NN |
| paid_at | timestamp |  | NN |

## ratings

Stars (1-5) given by a passenger for a completed ride.

| Column | Type | Keys | Null |
|---|---|---|---|
| rating_id | integer | PK | NN |
| ride_id | integer | FK -> ride_passengers UQ | NN |
| passenger_id | integer | FK -> ride_passengers UQ | NN |
| stars | smallint |  | NN |
| comment | varchar(200) |  |  |
| created_at | timestamp |  | NN |

## complaints

Passenger complaints and how they were handled.

| Column | Type | Keys | Null |
|---|---|---|---|
| complaint_id | integer | PK | NN |
| ride_id | integer | FK -> rides |  |
| passenger_id | integer | FK -> passengers | NN |
| category | varchar(20) |  | NN |
| description | varchar(300) |  | NN |
| status | varchar(15) |  | NN |
| resolution | varchar(300) |  |  |
| handled_by | integer | FK -> users |  |
| created_at | timestamp |  | NN |
| resolved_at | timestamp |  |  |

## ride_earnings

How the fare of a completed ride was divided between driver, owner and KampusKar.

| Column | Type | Keys | Null |
|---|---|---|---|
| ride_id | integer | PK FK -> rides | NN |
| model_name | varchar(15) | FK -> revenue_models | NN |
| gross_fare | numeric(8,2) |  | NN |
| driver_amount | numeric(8,2) |  | NN |
| owner_amount | numeric(8,2) |  | NN |
| company_amount | numeric(8,2) |  | NN |
| recorded_at | timestamp |  | NN |

## commission_settlements

Weekly 5% commission owed and paid by independent drivers.

| Column | Type | Keys | Null |
|---|---|---|---|
| settlement_id | integer | PK | NN |
| driver_id | integer | FK -> drivers UQ | NN |
| week_start | date | UQ | NN |
| week_end | date |  | NN |
| amount_due | numeric(10,2) |  | NN |
| amount_paid | numeric(10,2) |  | NN |
| method | varchar(15) |  |  |
| reference | varchar(30) |  |  |
| status | varchar(10) |  | NN |
| settled_at | timestamp |  |  |

## sms_outbox

SMS confirmations queued for passengers and drivers.

| Column | Type | Keys | Null |
|---|---|---|---|
| sms_id | integer | PK | NN |
| user_id | integer | FK -> users | NN |
| ride_id | integer | FK -> rides |  |
| message | varchar(320) |  | NN |
| status | varchar(8) |  | NN |
| created_at | timestamp |  | NN |

## audit_log

History of important changes (ride status, approvals).

| Column | Type | Keys | Null |
|---|---|---|---|
| log_id | integer | PK | NN |
| table_name | varchar(30) |  | NN |
| record_id | integer |  | NN |
| action | varchar(40) |  | NN |
| old_value | varchar(120) |  |  |
| new_value | varchar(120) |  |  |
| changed_by | varchar(60) |  | NN |
| changed_at | timestamp |  | NN |
