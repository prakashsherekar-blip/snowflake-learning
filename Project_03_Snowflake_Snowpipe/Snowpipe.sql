-- ### Part 1: AWS Side — Bucket and Files  ### ---

-- Step 1.  AWS Side — Bucket and Files
    --  1.1 Create an S3 bucket : 
          --Console: S3 → Create bucket → keep defaults, block all public access stays ON.
          --Bucket Name : S3 Bucket : snowpipe-poc-demo-bucket-2026-dataengpro

   --  1.2 Create a folder prefix 
         -- Console: S3 -> snowpipe-poc-demo-bucket-2026-dataengpro -> create folder 
         -- folder prefix : /poc/customer/customers_01.csv

    -- 1.3 Upload sample file 
        --  Upload file : customers_01.csv
        -- Finel path: /poc/customer/customers_01.csv
-------------------------------------------------------------------------------------------------------------------- 

-- ### Part 2:  Snowflake Side — Storage Integration (IAM Round Trip) ### ---

-- Step 2. SNOWFLAKE SIDE -  Storage Integration (IAM Round Trip) Create Event Notifications
        -- Snowflake accesses S3 through a Storage Integration — an IAM role cross-account trust. This part is a "round trip":
        --  Snowflake → AWS → Snowflake.
        
    --  2.1 — Create the IAM policy (AWS side)
        -- S3 Console-> IAM -> Policy-> Create Policy
        -- {
        --   "Version": "2012-10-17",
        --  "Statement": [
                    -- {
                        -- "Effect": "Allow",
                        -- "Action": ["s3:GetObject", "s3:GetObjectVersion"],
                        -- "Resource": "arn:aws:s3:::<BucketName>/<prefix>/*"
                    -- },
                    -- {
                            -- "Effect": "Allow",
                            -- "Action": ["s3:ListBucket", "s3:GetBucketLocation"],
                            -- "Resource": "arn:aws:s3:::<BucketName>",
                            -- "Condition": {
                                 -- "StringLike": { "s3:prefix": ["<prefix>*"] }
                                      -- }
                    -- }
                -- ]
        -- }

      --  Note Polcy ARN: arn:aws:iam::251449247199:policy/snowpipe-s3-access

      

    --  2.2 — Create the IAM policy (AWS side)
    --arn:aws:iam::251449247199:role/snowpipe-s3-role

--aws iam attach-role-policy --role-name snowpipe-s3-role \
--policy-arn arn:aws:iam::123456789012:policy/snowpipe-s3-access
--note the Role ARN: arn:aws:iam::251449247199:role/snowpipe-s3-role



    --  2.3 — Create the Storage Integration (Snowflake side)

CREATE OR REPLACE STORAGE INTEGRATION snowpipe_s3_int
TYPE = EXTERNAL_STAGE
STORAGE_PROVIDER = 'S3'
ENABLED = TRUE
STORAGE_AWS_ROLE_ARN = 'arn:aws:iam::251449247199:role/snowpipe-s3-role1'
STORAGE_ALLOWED_LOCATIONS = ('s3://snowpipe-poc-demo-bucket-2026-dataengpro/poc/customer/');

    -- 2.4 — Get Snowflake's AWS account + External ID
    DESC INTEGRATION snowpipe_s3_int;


    --STORAGE_AWS_IAM_USER_ARN = arn:aws:iam::695071478715:user/pgdc2000-s
    --STORAGE_AWS_EXTERNAL_ID = DL56177_SFCRole=4_v6NA33PD8W9aVePsJjsK7pru5BE=


    -- 2.5 — Update the IAM trust policy (round trip complete)

            --  {
            -- "Version": "2012-10-17",
            -- "Statement": [
            -- {
            -- "Effect": "Allow",
            -- "Principal": { "AWS": "arn:aws:iam::968274538102:user/abc12300" },
            -- "Action": "sts:AssumeRole",
            -- "Condition": {
            -- "StringEquals": { "sts:ExternalId": "abc12300_SFCROLE=..." }
            -- }
            -- }
            -- ]
            -- }

  -- 2.5 Validate Storage Integration
SELECT SYSTEM$VALIDATE_STORAGE_INTEGRATION(
  'SNOWPIPE_S3_INT',
  's3://snowpipe-poc-demo-bucket-2026-dataengpro/poc/customer/*',
  'customers_01.csv',
  'all'
);
------------------------------------------------------------------

-- ################### Part 3:  Snowflake Side — Format, Table, Stage ################### ---

-- Step 3.1 — File format
CREATE OR REPLACE FILE FORMAT my_csv_format
    TYPE = CSV
    FIELD_DELIMITER = ','
    SKIP_HEADER = 1
    FIELD_OPTIONALLY_ENCLOSED_BY = '"'
    EMPTY_FIELD_AS_NULL = TRUE;


DESC FILE FORMAT my_csv_format;


-- 3.2  Create Stage 
CREATE or replace STAGE demo_db.public.snowpipe_s3_stage
  STORAGE_INTEGRATION = SNOWPIPE_S3_INT
  URL = 's3://snowpipe-poc-demo-bucket-2026-dataengpro/poc/customer/'
  FILE_FORMAT = my_csv_format;

  LIST @snowpipe_s3_stage;

-- 3.3 Sanity Check (Preview before piping )

SELECT $1, $2, $9, $11 FROM @snowpipe_s3_stage (PATTERN => '.*customers_0[1-3][.]csv') LIMIT 10;
SELECT COUNT(*) FROM @snowpipe_s3_stage (PATTERN => '.*customers.*[.]csv');


-- 3.4 Create Table 

CREATE OR REPLACE TABLE snowpipe_customers (
    customer_id      VARCHAR,
    first_name       VARCHAR,
    last_name        VARCHAR,
    email            VARCHAR,
    phone            VARCHAR,
    city             VARCHAR,
    state            VARCHAR,
    country          VARCHAR,
    signup_date      DATE,
    loyalty_tier     VARCHAR,
    total_purchases  INTEGER,
    is_active        BOOLEAN
);

SELECT * from snowpipe_customers;

-- ################### Part 4:  Create the Pipe ################### ---
-- 4.1 Create the pipe object 

CREATE OR REPLACE PIPE customers_pipe
AUTO_INGEST = TRUE
AS
COPY INTO snowpipe_customers
FROM @snowpipe_s3_stage
PATTERN = '.*customers.*[.]csv';


--The file format is inherited from the stage. The pipe's COPY definition is stored and re-executed automatically whenever new files are

-- Step 4.2 — Get the SQS notification channel ARN

Show pipes;

--ARN : arn:aws:sqs:us-east-1:695071478715:sf-snowpipe-AIDA2DVL5CO5ZO65PNL5L-DCJ2hldH-sGsUKP4HybMdg

-- 4.3 — Grant pipe privileges (best practice)

--GRANT OPERATE, MONITOR ON PIPE CUSTOMERS_PIPE TO ROLE MY_ETL_ROLE;


-- ###### Part 5:  Wire S3 Event Notifications to Snowpipe ########### ---

--ARN of snowpipe:  arn:aws:sqs:us-east-1:695071478715:sf-snowpipe-AIDA2DVL5CO5ZO65PNL5L-DCJ2hldH-sGsUKP4HybMdg

-- Step 5.1 — Create the event notification (Console)
-- 1. S3 → your bucket → Properties tab
-- 2. Event notifications → Create event notification
-- 3. Name: snowpipe-trigger
-- 4. Event types: check All object create events ( s3:ObjectCreated:* )
-- 5. Destination: SQS queue → paste the ARN from Step 4.2
-- 6. (Optional) Prefix filter: poc/customers/
-- 7. Save



-- ###### Part 6:  Test End to End ---
    -- Step 6.1 — Drop a NEW file into S3

      SHOW PIPES;
    --Step 6.2 — Watch the pipe (wait 1–2 minutes)

SELECT SYSTEM$PIPE_STATUS('CUSTOMERS_PIPE');

    -- Step 6.3 — Verify the data landed

    SELECT count(*) from snowpipe_customers;
SHOW PIPES;
--arn:aws:sqs:us-east-1:695071478715:sf-snowpipe-AIDA2DVL5CO5ZO65PNL5L-DCJ2hldH-sGsUKP4HybMdg
--arn:aws:sqs:us-east-1:695071478715:sf-snowpipe-AIDA2DVL5CO5ZO65PNL5L-DCJ2hldH-sGsUKP4HybMdg
--DELETE From snowpipe_customers;

ls @snowpipe_s3_stage;


SELECT file_name, status, last_load_time
FROM TABLE(INFORMATION_SCHEMA.COPY_HISTORY(
TABLE_NAME => 'snowpipe_customers',
START_TIME => DATEADD('hour', -1, CURRENT_TIMESTAMP())
));

SELECT SYSTEM$PIPE_STATUS('CUSTOMERS_PIPE');

ALTER PIPE Demo_DB.public.CUSTOMERS_PIPE REFRESH;


-- ###### Part 7:  PAUSE - RESUME  ######---


--here are three levels of "stopping" Snowpipe, depending on what you want:
SELECT SYSTEM$PIPE_STATUS('CUSTOMERS_PIPE');

--7.1. Pause the pipe (temporary, reversible)

ALTER PIPE customers_pipe SET PIPE_EXECUTION_PAUSED = TRUE;
-- Files can still land in S3; events queue up in SQS
-- When you resume, Snowpipe catches up on pending files:

ALTER PIPE customers_pipe SET PIPE_EXECUTION_PAUSED = FALSE;
-- Check state: SELECT SYSTEM$PIPE_STATUS('CUSTOMERS_PIPE'); → executionState: PAUSED

--Use when: debugging, maintenance window, stopping costs temporarily without losing events.


DESC PIPE Demo_DB.public.CUSTOMERS_PIPE;

SHOW PIPES LIKE 'CUSTOMERS_PIPE'
IN SCHEMA Demo_DB.public;



SELECT *
FROM TABLE(INFORMATION_SCHEMA.PIPE_USAGE_HISTORY(
DATE_RANGE_START => DATEADD('day', -7, CURRENT_TIMESTAMP()),
DATE_RANGE_END => CURRENT_TIMESTAMP()
));


---#### Part 8 Cleanup (Avoid Surprise Charges) ##---

DROP PIPE IF EXISTS CUSTOMERS_PIPE;
DROP STAGE IF EXISTS snowpipe_s3_stage;
DROP TABLE IF EXISTS snowpipe_customers;
DROP FILE FORMAT IF EXISTS MY_CSV_FORMAT;
DROP INTEGRATION IF EXISTS SNOWPIPE_S3_INT;