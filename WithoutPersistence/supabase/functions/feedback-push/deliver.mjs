export async function deliver(job, jwt, send = fetch) {
  const host = job.sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
  const response = await send(`https://${host}/3/device/${job.token}`, {
    method: "POST", signal: AbortSignal.timeout(8000),
    headers: {authorization: `bearer ${jwt}`, "apns-topic":"com.yunshengtech.appmanagement",
      "apns-push-type":"alert", "apns-collapse-id":"feedback-inbox"},
    body: JSON.stringify({aps:{alert:{title:"云盛应用管理",body:"收到新客户反馈，请打开客户反馈查看。"},sound:"default"}})
  });
  if (response.ok) return "sent";
  if (response.status === 410 || (response.status === 400 && (await response.json()).reason === "BadDeviceToken")) return "invalid";
  return "retry";
}
