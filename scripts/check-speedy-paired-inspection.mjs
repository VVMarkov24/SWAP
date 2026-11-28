#!/usr/bin/env node

import { pathToFileURL } from "node:url";

const API_URL = "https://api.speedy.bg/v1/validation/shipment";
const REQUEST_TIMEOUT_MS = 15_000;

export function buildValidationRequest(config) {
  return {
    userName: config.username,
    password: config.password,
    language: "EN",
    sender: {
      phone1: { number: config.senderPhone },
      clientName: config.senderName,
      privatePerson: true,
      dropoffOfficeId: config.senderOfficeId,
    },
    recipient: {
      phone1: { number: config.recipientPhone },
      clientName: config.recipientName,
      privatePerson: true,
      pickupOfficeId: config.recipientOfficeId,
    },
    service: {
      serviceId: config.serviceId,
      additionalServices: {
        obpd: {
          option: config.option,
          returnShipmentServiceId: config.obpdReturnServiceId,
          returnShipmentPayer: "SENDER",
        },
        returns: {
          swap: {
            serviceId: config.swapReturnServiceId,
            parcelsCount: 1,
            returnToOfficeId: config.returnOfficeId,
          },
        },
      },
    },
    content: {
      parcelsCount: 1,
      totalWeight: config.weightKg,
      contents: "Personal item",
      package: "Parcel",
    },
    payment: {
      courierServicePayer: "SENDER",
    },
  };
}

export function classifyValidationResponse(status, body) {
  if (status === 401 || status === 403) return "authentication";
  if (!body || typeof body !== "object" || Array.isArray(body)) return "invalid_response";

  if (body.valid === true && !body.error && status >= 200 && status < 300) {
    return "accepted";
  }
  if (body.valid === false && status >= 200 && status < 300) {
    return "rejected";
  }
  if (status === 400 || status === 422) return "invalid_request";
  if (status < 200 || status >= 300) return "inconclusive";
  return "invalid_response";
}

export async function checkSpeedyValidation(config, fetchImpl = fetch) {
  let response;
  try {
    response = await fetchImpl(API_URL, {
      method: "POST",
      headers: { "content-type": "application/json; charset=utf-8" },
      body: JSON.stringify(buildValidationRequest(config)),
      redirect: "error",
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    });
  } catch {
    return "inconclusive";
  }

  if (response.status === 401 || response.status === 403) return "authentication";
  if (response.status === 400 || response.status === 422) return "invalid_request";
  if (response.status < 200 || response.status >= 300) return "inconclusive";

  let body;
  try {
    body = await response.json();
  } catch {
    return "invalid_response";
  }
  return classifyValidationResponse(response.status, body);
}

function required(env, name) {
  const value = env[name]?.trim();
  if (!value) throw new Error(`Missing required environment variable ${name}.`);
  return value;
}

function positiveInteger(env, name) {
  const value = required(env, name);
  if (!/^\d+$/.test(value) || Number(value) < 1) {
    throw new Error(`${name} must be a positive integer.`);
  }
  return Number(value);
}

function positiveDecimal(env, name) {
  const value = required(env, name);
  if (!/^\d+(\.\d+)?$/.test(value) || Number(value) <= 0) {
    throw new Error(`${name} must be a positive number.`);
  }
  return Number(value);
}

export function readConfig(env = process.env) {
  const option = (env.SPEEDY_INSPECTION_OPTION ?? "TEST").trim().toUpperCase();
  if (!new Set(["OPEN", "TEST"]).has(option)) {
    throw new Error("SPEEDY_INSPECTION_OPTION must be OPEN or TEST.");
  }

  return {
    username: required(env, "SPEEDY_USERNAME"),
    password: required(env, "SPEEDY_PASSWORD"),
    senderName: required(env, "SPEEDY_SENDER_NAME"),
    senderPhone: required(env, "SPEEDY_SENDER_PHONE"),
    recipientName: required(env, "SPEEDY_RECIPIENT_NAME"),
    recipientPhone: required(env, "SPEEDY_RECIPIENT_PHONE"),
    senderOfficeId: positiveInteger(env, "SPEEDY_SENDER_OFFICE_ID"),
    recipientOfficeId: positiveInteger(env, "SPEEDY_RECIPIENT_OFFICE_ID"),
    returnOfficeId: positiveInteger(env, "SPEEDY_RETURN_OFFICE_ID"),
    serviceId: positiveInteger(env, "SPEEDY_SERVICE_ID"),
    obpdReturnServiceId: positiveInteger(env, "SPEEDY_OBPD_RETURN_SERVICE_ID"),
    swapReturnServiceId: positiveInteger(env, "SPEEDY_SWAP_RETURN_SERVICE_ID"),
    weightKg: positiveDecimal(env, "SPEEDY_PARCEL_WEIGHT_KG"),
    option,
  };
}

function printHelp() {
  process.stdout.write(`Speedy paired inspection preflight\n\n`);
  process.stdout.write(`POSTs one validation-only request to ${API_URL}. It never creates a shipment or label.\n`);
  process.stdout.write(`Use Speedy-issued test credentials and staffed office/service IDs. See docs/speedy-paired-inspection.md.\n`);
}

export async function main(env = process.env) {
  if (process.argv.includes("--help") || process.argv.includes("-h")) {
    printHelp();
    return 0;
  }

  let config;
  try {
    config = readConfig(env);
  } catch (error) {
    process.stderr.write(`${error.message}\nRun with --help for details.\n`);
    return 2;
  }

  const outcome = await checkSpeedyValidation(config);
  const messages = {
    accepted: "Speedy accepted this combined option set for validation with these account, service, and office settings.",
    rejected: "Speedy marked the shipment validation invalid. This alone does not identify which setting failed, so review the returned result with Speedy.",
    authentication: "Speedy did not authenticate this request. Check the test account credentials and permissions.",
    invalid_request: "Speedy rejected the request as invalid. Check the entered IDs and request requirements.",
    invalid_response: "Speedy returned an unreadable or unexpected validation response.",
    inconclusive: "The validation result is inconclusive. Check connectivity, service availability, and Speedy's response status.",
  };

  process.stdout.write(`${outcome.toUpperCase()}: ${messages[outcome]}\n`);
  if (outcome === "accepted") {
    process.stdout.write("This confirms request validation only. Confirm actual office inspection, refusal, and reverse-parcel handling with Speedy before enabling delivery.\n");
    return 0;
  }
  return outcome === "authentication" || outcome === "invalid_request" ? 2 : 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = await main();
}
