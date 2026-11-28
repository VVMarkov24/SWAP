# Speedy paired inspection preflight

The script checks whether a Speedy account accepts an office-to-office parcel that includes both Open/Test and Speedy's reverse `SWAP` service. It sends one request to `POST https://api.speedy.bg/v1/validation/shipment`. It never calls shipment creation, printing, or booking endpoints. The request omits COD.

Speedy's API defines Open/Test and `returns.swap` as separate additional services, and says availability depends on service and destination configuration. Its public docs do not establish whether Speedy enables this combination for a particular account, service, or office pair. The official Open and Test page says inspection can be requested without COD. A validation response of `valid: true` confirms the submitted settings pass this API validation for that account. It does not prove that a recipient can inspect the specific type of parcel at both staffed offices, that a refusal and the paired return parcel behave as SWAP expects, or what happens if either party does not collect. Confirm those operating details with Speedy before enabling the app flow.

## Get a test account

Speedy's API documentation says to request test credentials from `eps@speedy.bg`, including a name, company name, and direct phone number. Confirm with Speedy which base URL to use for the test account. The published API base URL is `https://api.speedy.bg/v1`.

Ask Speedy to provide or confirm the staffed-office IDs and the primary and reverse service IDs for the test. Do not use a live account or submit real customer contact details to this preflight. Keep the test username and password out of source control and shell history.

## Run the check

Set these environment variables in a local secret manager or a private shell session, then run the script. Keep both return service IDs explicit because Speedy may configure them differently.

```sh
export SPEEDY_USERNAME='test account username'
export SPEEDY_PASSWORD='test account password'
export SPEEDY_SENDER_NAME='Speedy approved test sender name'
export SPEEDY_SENDER_PHONE='Speedy approved test sender phone'
export SPEEDY_RECIPIENT_NAME='Speedy approved test recipient name'
export SPEEDY_RECIPIENT_PHONE='Speedy approved test recipient phone'
export SPEEDY_SENDER_OFFICE_ID='staffed sender office ID'
export SPEEDY_RECIPIENT_OFFICE_ID='staffed recipient office ID'
export SPEEDY_RETURN_OFFICE_ID='staffed office ID for the paired return'
export SPEEDY_SERVICE_ID='primary parcel service ID'
export SPEEDY_OBPD_RETURN_SERVICE_ID='service ID for a refused inspected parcel'
export SPEEDY_SWAP_RETURN_SERVICE_ID='service ID for the parcel handed over in exchange'
export SPEEDY_PARCEL_WEIGHT_KG='actual test parcel weight in kilograms'
export SPEEDY_INSPECTION_OPTION='TEST'

node scripts/check-speedy-paired-inspection.mjs
```

Use `OPEN` instead of `TEST` only if that is the exact inspection option under consideration. The script reports one of `ACCEPTED`, `REJECTED`, `AUTHENTICATION`, `INVALID_REQUEST`, `INVALID_RESPONSE`, or `INCONCLUSIVE`. It never prints request data or raw provider responses. An accepted preflight is necessary evidence for a paired inspection pilot, not a substitute for Speedy's confirmation of the refusal and exchange process.

## Evidence

- [Speedy API documentation](https://api.speedy.bg/api/docs/) describes `POST /validation/shipment`, the shared `ValidationResponse` shape, service-specific availability of additional options, `ShipmentOBPD`, and `ShipmentSWAPAdditionalService`.
- [Speedy Open and Test](https://www.speedy.bg/en/open-before-pay-and-test-before-pay) describes the inspection options, availability without COD, and the sender's choice of the refused parcel's return service and payer.
