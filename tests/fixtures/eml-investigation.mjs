// Synthetic inline forward: reserved .invalid domains and documentation IPs only.
export const brandName = "Pоrtаl"; // Cyrillic о and а mixed with Latin.
const quoted = [
  "---------- Forwarded message ---------",
  `De: ${brandName} <billing@unrelated.invalid>`,
  "Date: Mon, 7 Dec 2026 10:00:00 +0100",
  "Subject: Example invoice awaiting payment",
  "To: user@recipient.invalid",
  "",
  "Please sign in: https://www.brand.invalid/clients/",
].join("\r\n");
const html =
  "<div>---------- Forwarded message ---------<br>De: " +
  brandName +
  ' &lt;billing@unrelated.invalid&gt;<br>Date: Mon, 7 Dec 2026 10:00:00 +0100<br>Subject: Example invoice awaiting payment<br>To: user@recipient.invalid<br><br>Please sign in: <a href="https://brand.outside.invalid/path?ref=example">https://www.brand.invalid/clients/</a><a href="https://brand.outside.invalid/path?ref=example">https://www.brand.invalid/reset/</a><img src="https://image.invalid/tracker"><script>fetch("https://never.invalid/")</script></div>';
export const investigationMessage = [
  "From: Helpful Sender <forwarder@client.invalid>",
  "To: Analyst <analyst@support.invalid>",
  "Subject: Fwd: Example invoice awaiting payment",
  "Date: Mon, 7 Dec 2026 10:20:00 +0100",
  "Received: from relay.client.invalid (relay.client.invalid [192.0.2.42]) by mx.support.invalid with ESMTPS id example.2026.12.02.06.42.15; Mon, 7 Dec 2026 10:20:01 +0100",
  "Received: from [IPv6:2001:db8::42] by relay.client.invalid; Mon, 7 Dec 2026 10:20:00 +0100",
  "Authentication-Results: mx.support.invalid; spf=pass smtp.mailfrom=forwarder@client.invalid; dkim=pass header.d=client.invalid",
  "DKIM-Signature: v=1; a=rsa-sha256; d=client.invalid; s=example; h=from:to:subject; b=unverified",
  "MIME-Version: 1.0",
  "Content-Type: multipart/alternative; boundary=example-forward-boundary",
  "",
  "--example-forward-boundary",
  "Content-Type: text/plain; charset=utf-8",
  "Content-Transfer-Encoding: base64",
  "",
  Buffer.from(quoted).toString("base64"),
  "--example-forward-boundary",
  "Content-Type: text/html; charset=utf-8",
  "Content-Transfer-Encoding: base64",
  "",
  Buffer.from(html).toString("base64"),
  "--example-forward-boundary--",
  "",
].join("\r\n");
export const investigationBytes = new TextEncoder().encode(
  investigationMessage,
);
