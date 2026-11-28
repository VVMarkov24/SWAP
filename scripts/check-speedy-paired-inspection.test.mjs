import assert from "node:assert/strict";
import test from "node:test";
import {
  buildValidationRequest,
  checkSpeedyValidation,
  classifyValidationResponse,
  readConfig,
} from "./check-speedy-paired-inspection.mjs";

const testConfig = {
  username: "test-user",
  password: "test-password",
  senderName: "Test Sender",
  senderPhone: "+359888000001",
  recipientName: "Test Recipient",
  recipientPhone: "+359888000002",
  senderOfficeId: 1001,
  recipientOfficeId: 1002,
  returnOfficeId: 1001,
  serviceId: 505,
  obpdReturnServiceId: 505,
  swapReturnServiceId: 505,
  weightKg: 1,
  option: "TEST",
};

test("builds an office-to-office inspection and reverse-shipment validation request without COD", () => {
  const request = buildValidationRequest(testConfig);

  assert.equal(request.sender.dropoffOfficeId, 1001);
  assert.deepEqual(request.sender.phone1, { number: "+359888000001" });
  assert.equal(request.recipient.pickupOfficeId, 1002);
  assert.deepEqual(request.recipient.phone1, { number: "+359888000002" });
  assert.equal(request.service.additionalServices.obpd.option, "TEST");
  assert.equal(request.service.additionalServices.obpd.returnShipmentPayer, "SENDER");
  assert.deepEqual(request.service.additionalServices.returns.swap, {
    serviceId: 505,
    parcelsCount: 1,
    returnToOfficeId: 1001,
  });
  assert.equal("cod" in request.service.additionalServices, false);
  assert.equal("shipmentId" in request, false);
  assert.equal("id" in request, false);
});

test("requires credentials, actual service and office IDs, contacts, and parcel weight", () => {
  assert.throws(() => readConfig({}), /SPEEDY_USERNAME/);
  assert.throws(() => readConfig({ ...configEnv(), SPEEDY_SERVICE_ID: "0" }), /positive integer/);
  assert.throws(() => readConfig({ ...configEnv(), SPEEDY_INSPECTION_OPTION: "MAYBE" }), /OPEN or TEST/);
});

test("classifies validation responses without exposing provider response contents", () => {
  assert.equal(classifyValidationResponse(200, { valid: true }), "accepted");
  assert.equal(classifyValidationResponse(200, { valid: false }), "rejected");
  assert.equal(classifyValidationResponse(401, { error: "secret details" }), "authentication");
  assert.equal(classifyValidationResponse(400, { error: "secret details" }), "invalid_request");
  assert.equal(classifyValidationResponse(503, { error: "secret details" }), "inconclusive");
});

test("sends only the documented validation path and treats a valid response as accepted", async () => {
  let capturedUrl;
  let capturedRequest;
  let capturedOptions;
  const outcome = await checkSpeedyValidation(testConfig, async (url, request) => {
    capturedUrl = url;
    capturedOptions = request;
    capturedRequest = JSON.parse(request.body);
    return { status: 200, json: async () => ({ valid: true }) };
  });

  assert.equal(outcome, "accepted");
  assert.equal(capturedUrl, "https://api.speedy.bg/v1/validation/shipment");
  assert.equal(capturedRequest.password, "test-password");
  assert.equal("cod" in capturedRequest.service.additionalServices, false);
  assert.equal(capturedRequest.sender.phone1.number, "+359888000001");
  assert.equal(capturedOptions.redirect, "error");
});

test("treats network and malformed-response failures as inconclusive or invalid", async () => {
  assert.equal(await checkSpeedyValidation(testConfig, async () => { throw new Error("private network detail"); }), "inconclusive");
  assert.equal(await checkSpeedyValidation(testConfig, async () => ({ status: 200, json: async () => { throw new Error("private response detail"); } })), "invalid_response");
});

function configEnv() {
  return {
    SPEEDY_USERNAME: "test-user",
    SPEEDY_PASSWORD: "test-password",
    SPEEDY_SENDER_NAME: "Test Sender",
    SPEEDY_SENDER_PHONE: "+359888000001",
    SPEEDY_RECIPIENT_NAME: "Test Recipient",
    SPEEDY_RECIPIENT_PHONE: "+359888000002",
    SPEEDY_SENDER_OFFICE_ID: "1001",
    SPEEDY_RECIPIENT_OFFICE_ID: "1002",
    SPEEDY_RETURN_OFFICE_ID: "1001",
    SPEEDY_SERVICE_ID: "505",
    SPEEDY_OBPD_RETURN_SERVICE_ID: "505",
    SPEEDY_SWAP_RETURN_SERVICE_ID: "505",
    SPEEDY_PARCEL_WEIGHT_KG: "1",
  };
}
