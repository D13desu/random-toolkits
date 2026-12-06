import {Buffer} from 'node:buffer';
export const attachment=Uint8Array.from({length:96},(_,i)=>(i*19)%256);
export const embedded='From: inner@example.org\r\nTo: bob@example.net\r\nSubject: Attached message\r\n\r\nInner content\r\n';
export const html='<html><head><title>Message</title></head><body><p>Hello Bob</p><a href="https://destination.example.invalid/signin?a=1&amp;b=2">https://bank.example.org</a><img src="https://pixels.example.invalid/track.gif"><script>globalThis.__emlExecuted=true;fetch("https://script.example.invalid");</script><form action="https://forms.example.invalid/collect"><input name="password"></form></body></html>';
const b64=data=>Buffer.from(data).toString('base64').match(/.{1,64}/g).join('\r\n');
export const message=[
 'From: =?UTF-8?B?RG9lLCBKYW5l?= <jane@example.org>',
 'To: Bob <bob@example.net>',
 'Reply-To: Help <help@reply.example>',
 'Return-Path: <bounce@mailer.example>',
 'Subject: =?UTF-8?Q?Quarterly_=E2=80=93_report?=',
 'Date: Sun, 6 Dec 2026 12:00:00 +0100',
 'Message-ID: <synthetic-1@example.org>',
 'Received: from relay.example.org (relay.example.org [192.0.2.20])',
 ' by mx.example.net with ESMTPS; Sun, 6 Dec 2026 12:00:02 +0100',
 'Received: from sender.example.org ([198.51.100.10]) by relay.example.org with ESMTP; Sun, 6 Dec 2026 12:00:00 +0100',
 'Authentication-Results: mx.example.net; spf=fail (comment dkim=fail);',
 ' dkim=pass header.d=example.org; dmarc=fail header.from=example.org',
 'DKIM-Signature: v=1; a=rsa-sha256; d=example.org; s=mail;',
 ' h=from:to:subject; bh=not-a-verified-hash; b=not-a-verified-signature',
 'List-Unsubscribe: <mailto:unsubscribe@example.org>, <https://lists.example.org/unsubscribe>',
 'X-Note: first', 'X-Note: second',
 'MIME-Version: 1.0', 'Content-Type: multipart/mixed; boundary="outer"', '',
 'Ignored MIME preamble', '--outer', 'Content-Type: multipart/alternative; boundary="inner"', '',
 '--inner', 'Content-Type: text/plain; charset=utf-8', 'Content-Transfer-Encoding: quoted-printable', '',
 'Hello Bob,', 'Visit https://plain.example.org/message', 'Decoded check: =E2=9C=93',
 '--inner', 'Content-Type: text/html; charset=utf-8', 'Content-Transfer-Encoding: base64', '',b64(html),
 '--inner--', '--outer', 'Content-Type: application/octet-stream',
 "Content-Disposition: attachment; filename*0*=utf-8''%E6%96%87; filename*1*=%E4%BB%B6.bin",'Content-Transfer-Encoding: base64','',b64(attachment),
 '--outer','Content-Type: message/rfc822','Content-Transfer-Encoding: base64','',b64(embedded),
 '--outer','Content-Type: image/png','Content-Disposition: inline; filename="logo.png"','Content-ID: <logo>','Content-Transfer-Encoding: base64','','iVBORw0KGgo=',
 '--outer--','Epilogue',''
].join('\r\n');
export const messageBytes=new TextEncoder().encode(message);
