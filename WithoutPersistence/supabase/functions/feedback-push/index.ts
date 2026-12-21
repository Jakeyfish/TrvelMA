import { createClient } from "npm:@supabase/supabase-js@2";
import { deliver } from "./deliver.mjs";
const b64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
const encode = (value: unknown) => b64url(new TextEncoder().encode(JSON.stringify(value)));
let cachedToken: { value: string; expires: number } | undefined;

async function providerToken(): Promise<string | undefined> {
  const pem = Deno.env.get("ADMIN_APNS_PRIVATE_KEY");
  const kid = Deno.env.get("ADMIN_APNS_KEY_ID");
  const issuer = Deno.env.get("ADMIN_APNS_TEAM_ID");
  if (!pem || !kid || !issuer) return;
  const now = Math.floor(Date.now()/1000);
  if (cachedToken && cachedToken.expires > now) return cachedToken.value;
  const bytes = Uint8Array.from(atob(pem.replace(/-----[^-]+-----|\s/g, "")), c => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", bytes, {name:"ECDSA", namedCurve:"P-256"}, false, ["sign"]);
  const input = `${encode({alg:"ES256",kid})}.${encode({iss:issuer,iat:now})}`;
  const signature = await crypto.subtle.sign({name:"ECDSA", hash:"SHA-256"}, key, new TextEncoder().encode(input));
  const value = `${input}.${b64url(new Uint8Array(signature))}`;
  cachedToken = {value,expires:now+3000};
  return value;
}

Deno.serve(async req => {
  const secret = Deno.env.get("FEEDBACK_PUSH_SECRET");
  if (req.method !== "POST" || !secret || req.headers.get("Authorization") !== `Bearer ${secret}`) return new Response(null,{status:403});
  try {
    const jwt = await providerToken();
    if (!jwt) return new Response(null,{status:503});
    const db = createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const {data,error} = await db.rpc("feedback_delivery");
    if (error) throw error;
    await Promise.all(data.map(async (job:{token:string,id:string,sandbox:boolean}) => {
      const result = await deliver(job,jwt);
      if (result !== "retry") {
        const {error} = await db.rpc("feedback_delivery",{p_done:job.id,p_invalid:result==="invalid"});
        if (error) throw error;
      }
    }));
    return new Response(null,{status:204});
  } catch { return new Response(null,{status:503}); }
});
