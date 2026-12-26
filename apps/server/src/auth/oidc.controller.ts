import { mobileExchangeInputSchema, type AuthResponse } from "@moment/dto";
import type { Request, Response } from "express";
import {
  Body,
  Controller,
  Get,
  Post,
  Req,
  Res,
  UnauthorizedError,
} from "routing-controllers";
import { Service } from "typedi";
import { AuthService } from "./auth.service.js";
import { begin, complete, confirmLink, enabled } from "./oidc.service.js";
import { mobilePage, mobileFailure, redeemMobile } from "./oidc-mobile.js";

function finish(response: Response, location: string) {
  const page = mobilePage(location);
  if (page) return response.set(page.headers).type("html").send(page.html);
  response
    .set({ "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" })
    .redirect(location);
  return response;
}

@Controller("/auth/oidc")
@Service()
export class OidcController {
  constructor(private auth: AuthService) {}

  @Get("/status")
  status(@Res() response: Response) {
    return response.json({ enabled });
  }

  @Get("/start")
  start(@Req() request: Request, @Res() response: Response) {
    try {
      return finish(response, begin(request, response));
    } catch {
      return finish(response, mobileFailure);
    }
  }

  @Get("/callback")
  async callback(@Req() request: Request, @Res() response: Response) {
    try {
      return finish(response, await complete(request, response));
    } catch {
      return finish(response, mobileFailure);
    }
  }

  @Post("/mobile-exchange")
  async exchange(
    @Body() body: unknown,
    @Res() response: Response,
  ): Promise<Response<AuthResponse>> {
    response.set("Cache-Control", "no-store");
    const input = mobileExchangeInputSchema.parse(body);
    const grant = enabled ? redeemMobile(input) : undefined;
    if (!grant) throw new UnauthorizedError("INVALID_CREDENTIALS");
    if (grant.link)
      await confirmLink(grant.userId, grant.link, input.localPassword!);
    return response.json(await this.auth.mobileSession(grant.userId));
  }
}
