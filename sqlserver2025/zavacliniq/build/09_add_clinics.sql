/* ============================================================================
   ZavaClinIQ – Step 9: Clinics & Patient Seed Data

   Creates ref.States, org.Clinics (25 locations), and care.PatientClinic, then
   seeds patient vitals (care.PatientVitals) and care plans (care.PatientCarePlan).
   Independent of the embedding pipeline — safe to run last.

   Run against:  zavacliniq
============================================================================ */
/* ---------------------------------------------------------------------------
   Reference lookup: US states — FK target for org.Clinics.StateCode.
   Seeded with the states referenced by the clinic rows below.
--------------------------------------------------------------------------- */
IF SCHEMA_ID('ref') IS NULL EXEC('CREATE SCHEMA ref');
GO
DROP TABLE IF EXISTS ref.States;
GO
CREATE TABLE ref.States(
    StateCode  CHAR(2)       NOT NULL PRIMARY KEY,
    StateName  NVARCHAR(100) NOT NULL
);
GO
INSERT INTO ref.States (StateCode, StateName) VALUES
('TX','Texas'), ('NM','New Mexico'), ('AZ','Arizona'), ('CO','Colorado'),
('MO','Missouri'), ('MN','Minnesota'), ('ID','Idaho'), ('OH','Ohio'),
('NY','New York'), ('FL','Florida');
GO

CREATE SCHEMA org;
GO
CREATE TABLE org.Clinics(
    ClinicId         INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    ClinicGUID       UNIQUEIDENTIFIER NOT NULL UNIQUE DEFAULT NEWID(),
    ClinicCode       NVARCHAR(10) NOT NULL UNIQUE, -- e.g., CL001..CL025
    ClinicName       NVARCHAR(200) NOT NULL,       -- "ClinIQ - <City>"
    AddressLine1     NVARCHAR(200) NOT NULL,
    AddressLine2     NVARCHAR(200) NULL,
    City             NVARCHAR(100) NOT NULL,
    StateCode        CHAR(2) NOT NULL FOREIGN KEY REFERENCES ref.States(StateCode),
    PostalCode       NVARCHAR(20) NOT NULL,
    TimeZoneName     NVARCHAR(100) NOT NULL,       -- e.g., "Central Standard Time"
    IsRural          BIT NOT NULL DEFAULT(0),
    OpenDate         DATE NOT NULL,
    Active           BIT NOT NULL DEFAULT(1),
    CreatedAtUTC     DATETIME2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
    ModifiedAtUTC    DATETIME2(3) NULL,
    RowVer           ROWVERSION
);
GO
CREATE TABLE care.PatientClinic
(  ClinicId       INT,
   PatientId     NVARCHAR(64)  NOT NULL
);

INSERT INTO org.Clinics
(ClinicCode, ClinicName, AddressLine1, City, StateCode, PostalCode, TimeZoneName, IsRural, OpenDate)
VALUES
('CL001','ClinIQ - Dallas','100 Main St','Dallas','TX','75201','Central Standard Time',0,'2024-01-15'),
('CL002','ClinIQ - Irving','200 Oak Ave','Irving','TX','75039','Central Standard Time',0,'2024-02-01'),
('CL003','ClinIQ - Austin','300 River Rd','Austin','TX','78701','Central Standard Time',0,'2024-02-15'),
('CL004','ClinIQ - Houston','400 Bay St','Houston','TX','77002','Central Standard Time',0,'2024-03-01'),
('CL005','ClinIQ - San Antonio','500 Mission Blvd','San Antonio','TX','78205','Central Standard Time',0,'2024-03-15'),
('CL006','ClinIQ - Lubbock','101 Plains Dr','Lubbock','TX','79401','Central Standard Time',1,'2024-04-01'),
('CL007','ClinIQ - Amarillo','102 Panhandle Rd','Amarillo','TX','79101','Central Standard Time',1,'2024-04-15'),
('CL008','ClinIQ - Santa Fe','201 Canyon Rd','Santa Fe','NM','87501','Mountain Standard Time',1,'2024-05-01'),
('CL009','ClinIQ - Albuquerque','202 Central Ave','Albuquerque','NM','87102','Mountain Standard Time',0,'2024-05-15'),
('CL010','ClinIQ - Phoenix','301 Desert Blvd','Phoenix','AZ','85004','US Mountain Standard Time',0,'2024-06-01'),
('CL011','ClinIQ - Prescott','302 Granite St','Prescott','AZ','86301','US Mountain Standard Time',1,'2024-06-15'),
('CL012','ClinIQ - Denver','401 Mile High','Denver','CO','80202','Mountain Standard Time',0,'2024-07-01'),
('CL013','ClinIQ - Pueblo','402 Ark Valley','Pueblo','CO','81003','Mountain Standard Time',1,'2024-07-15'),
('CL014','ClinIQ - Kansas City','501 Plaza Ave','Kansas City','MO','64112','Central Standard Time',0,'2024-08-01'),
('CL015','ClinIQ - St Louis','502 Gateway Rd','St Louis','MO','63101','Central Standard Time',0,'2024-08-15'),
('CL016','ClinIQ - Minneapolis','601 Lakes Pkwy','Minneapolis','MN','55401','Central Standard Time',0,'2024-09-01'),
('CL017','ClinIQ - Duluth','602 Superior St','Duluth','MN','55802','Central Standard Time',1,'2024-09-15'),
('CL018','ClinIQ - Boise','701 River St','Boise','ID','83702','Mountain Standard Time',0,'2024-10-01'),
('CL019','ClinIQ - Idaho Falls','702 Snake River Rd','Idaho Falls','ID','83402','Mountain Standard Time',1,'2024-10-15'),
('CL020','ClinIQ - Cleveland','801 Lake Ave','Cleveland','OH','44114','Eastern Standard Time',0,'2024-11-01'),
('CL021','ClinIQ - Cincinnati','802 Queen City','Cincinnati','OH','45202','Eastern Standard Time',0,'2024-11-15'),
('CL022','ClinIQ - Albany','901 Capitol Hill','Albany','NY','12207','Eastern Standard Time',0,'2024-12-01'),
('CL023','ClinIQ - Utica','902 Mohawk St','Utica','NY','13501','Eastern Standard Time',1,'2024-12-15'),
('CL024','ClinIQ - Jacksonville','1001 Riverwalk','Jacksonville','FL','32202','Eastern Standard Time',0,'2025-01-05'),
('CL025','ClinIQ - Lake City','1002 Suwannee Ave','Lake City','FL','32025','Eastern Standard Time',1,'2025-01-15');
GO

-- Need some data for Patient Vitals and Patient care plan across clinics
SET NOCOUNT ON;
-- Vitals for P-1001 .. P-1005

INSERT INTO care.PatientVitals (PatientId, PatientVitals) VALUES
(N'P-1001', N'{
  "recordedUtc": "' + CONVERT(varchar(33), SYSUTCDATETIME(), 126) + N'",
  "bp":   { "systolic": 132, "diastolic": 82, "unit": "mmHg" },
  "hr":   { "value": 78, "unit": "bpm" },
  "rr":   { "value": 16, "unit": "rpm" },
  "spo2": { "value": 97, "unit": "%" },
  "temp": { "value": 36.9, "unit": "C" },
  "bmi":  { "value": 28.1, "unit": "kg/m2" },
  "notes": "Fasting; no acute distress"
}');

INSERT INTO care.PatientVitals (PatientId, PatientVitals) VALUES
(N'P-1002', N'{
  "recordedUtc": "' + CONVERT(varchar(33), SYSUTCDATETIME(), 126) + N'",
  "bp":   { "systolic": 118, "diastolic": 74, "unit": "mmHg" },
  "hr":   { "value": 84, "unit": "bpm" },
  "rr":   { "value": 20, "unit": "rpm" },
  "spo2": { "value": 94, "unit": "%" },
  "temp": { "value": 37.0, "unit": "C" },
  "bmi":  { "value": 24.7, "unit": "kg/m2" },
  "notes": "Mild wheeze on exertion reported"
}');

INSERT INTO care.PatientVitals (PatientId, PatientVitals) VALUES
(N'P-1003', N'{
  "recordedUtc": "' + CONVERT(varchar(33), SYSUTCDATETIME(), 126) + N'",
  "bp":   { "systolic": 110, "diastolic": 70, "unit": "mmHg" },
  "hr":   { "value": 66, "unit": "bpm" },
  "rr":   { "value": 14, "unit": "rpm" },
  "spo2": { "value": 99, "unit": "%" },
  "temp": { "value": 36.5, "unit": "C" },
  "bmi":  { "value": 22.3, "unit": "kg/m2" },
  "notes": "Annual wellness visit"
}');

INSERT INTO care.PatientVitals (PatientId, PatientVitals) VALUES
(N'P-1004', N'{
  "recordedUtc": "' + CONVERT(varchar(33), SYSUTCDATETIME(), 126) + N'",
  "bp":   { "systolic": 140, "diastolic": 90, "unit": "mmHg" },
  "hr":   { "value": 92, "unit": "bpm" },
  "rr":   { "value": 22, "unit": "rpm" },
  "spo2": { "value": 93, "unit": "%" },
  "temp": { "value": 37.2, "unit": "C" },
  "bmi":  { "value": 31.6, "unit": "kg/m2" },
  "notes": "Slight ankle edema; CHF history"
}');

INSERT INTO care.PatientVitals (PatientId, PatientVitals) VALUES
(N'P-1005', N'{
  "recordedUtc": "' + CONVERT(varchar(33), SYSUTCDATETIME(), 126) + N'",
  "bp":   { "systolic": 116, "diastolic": 72, "unit": "mmHg" },
  "hr":   { "value": 80, "unit": "bpm" },
  "rr":   { "value": 16, "unit": "rpm" },
  "spo2": { "value": 98, "unit": "%" },
  "temp": { "value": 36.8, "unit": "C" },
  "bmi":  { "value": 26.9, "unit": "kg/m2" },
  "notes": "Prenatal check—no complaints"
}');
GO

-- P-1001: Hypertension + T2D (role: MD by default)
INSERT INTO care.PatientCarePlan
(
    PatientId,
    CarePlanJson,
    DoctorNotes
)
VALUES
(
    N'P-1001',
    N'{
      "carePlanId": "CP-HTN-T2D-1001",
      "problems": [
        { "code": "I10",   "display": "Primary hypertension" },
        { "code": "E11.9", "display": "Type 2 diabetes mellitus without complications" }
      ],
      "goals": [
        { "name": "BP <130/80 mmHg", "targetDate": "' + CONVERT(varchar(33), DATEADD(day, 90, SYSUTCDATETIME()), 126) + N'" },
        { "name": "HbA1c <7.0%",     "targetDate": "' + CONVERT(varchar(33), DATEADD(day, 120, SYSUTCDATETIME()), 126) + N'" }
      ],
      "medications": [
        { "name": "Lisinopril", "dose": "10 mg",  "route": "PO", "freq": "qday" },
        { "name": "Metformin",  "dose": "500 mg", "route": "PO", "freq": "bid" }
      ],
      "activities": [
        { "type": "Lifestyle",  "description": "DASH diet + 150 min/week moderate activity" },
        { "type": "Monitoring", "description": "Home BP log, fasting glucose daily" }
      ],
      "followUp": { "when": "' + CONVERT(varchar(33), DATEADD(day, 30, SYSUTCDATETIME()), 126) + N'", "type": "Televisit" },
      "nextReviewUtc": "' + CONVERT(varchar(33), DATEADD(day, 30, SYSUTCDATETIME()), 126) + N'"
    }',
    N'Discussed medication adherence and diet; patient agrees to home monitoring.'
);
GO

-- P-1002: Persistent Asthma (role defaults to MD)
INSERT INTO care.PatientCarePlan
(
    PatientId,
    CarePlanJson,
    DoctorNotes
)
VALUES
(
    N'P-1002',
    N'{
      "carePlanId": "CP-ASTHMA-1002",
      "problems": [
        { "code": "J45.909", "display": "Unspecified asthma, uncomplicated" }
      ],
      "goals": [
        { "name": "No nocturnal symptoms", "targetDate": "' + CONVERT(varchar(33), DATEADD(day, 60, SYSUTCDATETIME()), 126) + N'" },
        { "name": "ACT score ≥ 20",        "targetDate": "' + CONVERT(varchar(33), DATEADD(day, 60, SYSUTCDATETIME()), 126) + N'" }
      ],
      "medications": [
        { "name": "Budesonide/Formoterol", "dose": "160/4.5", "route": "INH", "freq": "2 puffs bid" },
        { "name": "Albuterol",             "dose": "90 mcg", "route": "INH", "freq": "2 puffs PRN" }
      ],
      "activities": [
        { "type": "Education",        "description": "Inhaler technique review" },
        { "type": "Trigger Avoidance","description": "Dust-mite precautions" }
      ],
      "followUp": { "when": "' + CONVERT(varchar(33), DATEADD(day, 28, SYSUTCDATETIME()), 126) + N'", "type": "Clinic" },
      "nextReviewUtc": "' + CONVERT(varchar(33), DATEADD(day, 28, SYSUTCDATETIME()), 126) + N'"
    }',
    N'Spirometry scheduled; peak-flow diary started.'
);
GO

-- P-1004: CHF — explicitly set a non-MD role to exercise CHECK constraint
INSERT INTO care.PatientCarePlan
(
    PatientId,
    CarePlanJson,
    DoctorNotes,
    ClinicianRole
)
VALUES
(
    N'P-1004',
    N'{
      "carePlanId": "CP-CHF-1004",
      "problems": [
        { "code": "I50.2", "display": "Systolic (congestive) heart failure" }
      ],
      "goals": [
        { "name": "Weight stable (±1 kg)", "targetDate": "' + CONVERT(varchar(33), DATEADD(day, 30, SYSUTCDATETIME()), 126) + N'" },
        { "name": "NYHA class II",         "targetDate": "' + CONVERT(varchar(33), DATEADD(day, 90, SYSUTCDATETIME()), 126) + N'" }
      ],
      "medications": [
        { "name": "Sacubitril/Valsartan", "dose": "49/51 mg", "route": "PO", "freq": "bid" },
        { "name": "Furosemide",           "dose": "20 mg",    "route": "PO", "freq": "qday" }
      ],
      "activities": [
        { "type": "Monitoring", "description": "Daily weights; call if +2 kg in 48h" },
        { "type": "Diet",       "description": "<2 g sodium/day; 1.5 L fluids/day" }
      ],
      "followUp": { "when": "' + CONVERT(varchar(33), DATEADD(day, 14, SYSUTCDATETIME()), 126) + N'", "type": "Nurse check-in" },
      "nextReviewUtc": "' + CONVERT(varchar(33), DATEADD(day, 14, SYSUTCDATETIME()), 126) + N'"
    }',
    N'Edema mild; counseling on sodium restriction provided.',
    N'PA'
);

/* One random clinic per existing patient */

;WITH Patients AS (
    SELECT DISTINCT pv.PatientId
    FROM care.PatientVitals AS pv
    UNION
    SELECT DISTINCT pc.PatientId
    FROM care.PatientCarePlan AS pc
),
RandomClinic AS (
    SELECT c.ClinicId
    FROM org.Clinics AS c
)
INSERT INTO care.PatientClinic (ClinicId, PatientId)
SELECT TOP (1000000)    -- safety upper bound; effectively "all patients"
       rc.ClinicId,
       p.PatientId
FROM Patients AS p
CROSS APPLY (
    SELECT TOP (1) ClinicId
    FROM RandomClinic
    ORDER BY NEWID()
) AS rc;

