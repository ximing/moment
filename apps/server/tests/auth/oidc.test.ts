import "reflect-metadata";
import { createHash } from "node:crypto";
import { Container } from "typedi";
import { AuthService } from "../../src/auth/auth.service.js";
import { resolveAccount, confirmLink } from "../../src/auth/oidc.service.js";
import { mobileReturn, redeemMobile } from "../../src/auth/oidc-mobile.js";
import { closeDb, resetDb } from "../helpers/db.js";

beforeEach(resetDb);
afterAll(closeDb);

const issuer = "https://id.example/realms/test";
const email = "owner@example.org";
const password = "original-pass";
const identity = { sub: "subject", email };

test("verified email keeps the existing profile and a changed email cannot reassign it", async () => {
  const auth = Container.get(AuthService);
  const { user } = await auth.register({
    email,
    password,
    nickname: "Original",
  });
  expect(
    await resolveAccount(issuer, { ...identity, email_verified: true }),
  ).toEqual({ userId: user.id });
  expect(
    await resolveAccount(issuer, { ...identity, email: "another@example.org" }),
  ).toEqual({ userId: user.id });
  await expect(
    resolveAccount(issuer, { ...identity, sub: "other", email_verified: true }),
  ).rejects.toThrow("OIDC_CONFLICT");
  expect((await auth.login({ email, password })).user.nickname).toBe(
    "Original",
  );
});

test("an unverified email cannot take an existing account", async () => {
  const auth = Container.get(AuthService);
  const { user } = await auth.register({
    email,
    password,
    nickname: "Original",
  });
  const { userId, link } = await resolveAccount(issuer, identity);
  expect(link).toBeDefined();
  const verifier = "a".repeat(64);
  const code = mobileReturn(
    createHash("sha256").update(verifier).digest("hex"),
    userId,
    link,
  ).split("=")[1];
  expect(() => redeemMobile({ verifier, code })).toThrow("OIDC_LINK_REQUIRED");
  await expect(confirmLink(userId, link!, "wrong")).rejects.toThrow(
    "INVALID_CREDENTIALS",
  );
  expect((await resolveAccount(issuer, identity)).link).toBeDefined();
  const grant = redeemMobile({ verifier, code, localPassword: password })!;
  expect(
    redeemMobile({ verifier, code, localPassword: password }),
  ).toBeUndefined();
  await confirmLink(grant.userId, grant.link!, password);
  expect(await resolveAccount(issuer, identity)).toEqual({ userId: user.id });
});

test("first sign-in creates an empty account once and issues standard refreshable tokens", async () => {
  const login = await resolveAccount(issuer, identity);
  expect(await resolveAccount(issuer, identity)).toEqual(login);
  const auth = Container.get(AuthService);
  const session = await auth.mobileSession(login.userId);
  expect((await auth.refresh(session.tokens.refreshToken)).user.id).toBe(
    login.userId,
  );
});
