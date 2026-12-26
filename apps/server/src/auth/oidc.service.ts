import { createHash, randomBytes, randomUUID } from "node:crypto";
import { and, eq } from "drizzle-orm";
import type { Request, Response } from "express";
import { createRemoteJWKSet, jwtVerify, type JWTPayload } from "jose";
import { HttpError, UnauthorizedError } from "routing-controllers";
import { z } from "zod";
import { config } from "../config.js";
import { db } from "../db/index.js";
import { oidcIdentities, users } from "../db/schema.js";
import {
  mobileChallenge,
  mobileFailure,
  mobileReturn,
  type Link,
} from "./oidc-mobile.js";
import { hashPassword, verifyPassword } from "./password.js";

const secret = () => randomBytes(32).toString("base64url");
const cookie = "moment_oidc";
const lifetime = 600_000;
const settings = {
  issuer: config.OIDC_ISSUER.replace(/\/$/, ""),
  client: config.OIDC_CLIENT_ID,
  secret: config.OIDC_CLIENT_SECRET,
  redirect: config.OIDC_REDIRECT_URI,
  audience: config.OIDC_AUDIENCE,
};
export const enabled = Boolean(
  settings.client &&
  settings.secret &&
  settings.audience &&
  settings.issuer.startsWith("https://") &&
  settings.redirect.endsWith("/api/auth/oidc/callback") &&
  (settings.redirect.startsWith("https://") ||
    (config.NODE_ENV !== "production" &&
      settings.redirect.startsWith("http://localhost:"))),
);
const protocol = settings.issuer + "/protocol/openid-connect/";
const jwks = enabled
  ? createRemoteJWKSet(new URL(protocol + "certs"))
  : undefined;
const cookieOptions = {
  httpOnly: true,
  sameSite: "lax" as const,
  secure: settings.redirect.startsWith("https://"),
  path: "/api/auth/oidc",
};

type Attempt = {
  challenge: string;
  browser: string;
  nonce: string;
  verifier: string;
  expires: number;
};
const pending = new Map<string, Attempt>();

export function begin(req: Request, res: Response): string {
  const challenge = mobileChallenge(req.query);
  if (!enabled || !challenge) return mobileFailure;
  const now = Date.now();
  for (const [state, tx] of pending)
    if (tx.expires <= now) pending.delete(state);
  if (pending.size >= 4096) return mobileFailure;
  const state = secret();
  const tx = {
    challenge,
    nonce: secret(),
    browser: secret(),
    verifier: secret(),
    expires: now + lifetime,
  };
  pending.set(state, tx);
  res.cookie(cookie, tx.browser, { ...cookieOptions, maxAge: lifetime });
  return (
    protocol +
    "auth?" +
    new URLSearchParams({
      state,
      nonce: tx.nonce,
      response_type: "code",
      scope: "openid profile email",
      client_id: settings.client,
      redirect_uri: settings.redirect,
      code_challenge_method: "S256",
      code_challenge: createHash("sha256")
        .update(tx.verifier)
        .digest("base64url"),
    })
  );
}

export async function complete(req: Request, res: Response): Promise<string> {
  const { state, code, iss } = req.query;
  if (!jwks || typeof state !== "string") return mobileFailure;
  const tx = pending.get(state);
  if (
    !tx ||
    !req.headers.cookie
      ?.split(";")
      .some((pair) => pair.trim() === cookie + "=" + tx.browser)
  ) {
    return mobileFailure;
  }
  pending.delete(state);
  res.clearCookie(cookie, cookieOptions);
  if (
    tx.expires <= Date.now() ||
    req.query.error ||
    typeof code !== "string" ||
    !code ||
    code.length > 4096 ||
    (iss !== undefined && iss !== settings.issuer)
  )
    return mobileFailure;
  const response = await fetch(protocol + "token", {
    method: "POST",
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
    body: new URLSearchParams({
      grant_type: "authorization_code",
      code,
      client_id: settings.client,
      client_secret: settings.secret,
      redirect_uri: settings.redirect,
      code_verifier: tx.verifier,
    }),
  });
  if (!response.ok) return mobileFailure;
  const tokens = z
    .object({ access_token: z.string(), id_token: z.string() })
    .parse(await response.json());
  const opts = {
    issuer: settings.issuer,
    algorithms: ["RS256"],
    requiredClaims: ["sub", "iat", "exp"],
  };
  const { payload: access } = await jwtVerify(tokens.access_token, jwks, {
    ...opts,
    audience: settings.audience,
  });
  const { payload: id } = await jwtVerify(tokens.id_token, jwks, {
    ...opts,
    audience: settings.client,
  });
  if (
    !id.sub ||
    id.sub !== access.sub ||
    id.nonce !== tx.nonce ||
    access.azp !== settings.client ||
    (id.azp !== undefined && id.azp !== settings.client)
  )
    return mobileFailure;
  const account = await resolveAccount(settings.issuer, id);
  return mobileReturn(tx.challenge, account.userId, account.link);
}

export async function resolveAccount(
  issuer: string,
  claims: JWTPayload,
): Promise<{ userId: string; link?: Link }> {
  const subject = z.string().min(1).max(255).parse(claims.sub);
  const [known] = await db
    .select()
    .from(oidcIdentities)
    .where(
      and(
        eq(oidcIdentities.issuer, issuer),
        eq(oidcIdentities.subject, subject),
      ),
    )
    .limit(1);
  if (known) {
    if (known.subject !== subject || known.issuer !== issuer)
      throw new UnauthorizedError("OIDC_CONFLICT");
    return { userId: known.userId };
  }

  const email =
    claims.email == null
      ? "oidc-" +
        createHash("sha256")
          .update(issuer + "|" + subject)
          .digest("hex") +
        "@users.invalid"
      : z.string().trim().toLowerCase().email().max(255).parse(claims.email);
  const nickname = String(
    claims.name || claims.preferred_username || "时刻用户",
  ).slice(0, 50);
  return db.transaction(async (tx) => {
    const [owner] = await tx
      .select()
      .from(users)
      .where(eq(users.email, email))
      .limit(1);
    const userId = owner?.id ?? randomUUID();
    if (owner) {
      const [linked] = await tx
        .select()
        .from(oidcIdentities)
        .where(
          and(
            eq(oidcIdentities.userId, userId),
            eq(oidcIdentities.issuer, issuer),
          ),
        )
        .limit(1);
      if (linked) throw new HttpError(409, "OIDC_CONFLICT");
      // Never let a self-asserted email alone unlock existing private chains.
      if (
        claims.email_verified !== true ||
        owner.email.toLowerCase() !== email ||
        !claims.email
      ) {
        return { userId, link: { issuer, subject } };
      }
    } else {
      // Local password hashes are NOT NULL. No usable password is distributed.
      await tx
        .insert(users)
        .values({
          id: userId,
          email,
          nickname,
          passwordHash: await hashPassword(secret()),
        });
    }
    await tx
      .insert(oidcIdentities)
      .values({ id: randomUUID(), userId, issuer, subject });
    return { userId };
  });
}

export async function confirmLink(
  userId: string,
  link: Link,
  password: string,
) {
  await db.transaction(async (tx) => {
    const [user] = await tx
      .select()
      .from(users)
      .where(eq(users.id, userId))
      .limit(1)
      .for("update");
    if (!user || !(await verifyPassword(password, user.passwordHash))) {
      throw new UnauthorizedError("INVALID_CREDENTIALS");
    }
    await tx
      .insert(oidcIdentities)
      .values({ id: randomUUID(), userId, ...link });
  });
}
