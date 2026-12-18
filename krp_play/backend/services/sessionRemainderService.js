const crypto = require('crypto');

const REMINDER_LEAD_MINUTES = Number(process.env.REMINDER_LEAD_MINUTES || 30);

function getServiceAccount() {
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  if (!raw) return null;
  try {
    return JSON.parse(raw);
  } catch (err) {
    console.error('[ReminderService] Invalid FIREBASE_SERVICE_ACCOUNT_JSON:', err.message);
    return null;
  }
}

function base64Url(input) {
  return Buffer.from(input)
    .toString('base64')
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_');
}

async function getFcmAccessToken(sa) {
  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = base64Url(
    JSON.stringify({
      iss: sa.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: sa.token_uri || 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    })
  );
  const unsigned = `${header}.${claim}`;
  const signer = crypto.createSign('RSA-SHA256');
  signer.update(unsigned);
  const signature = base64Url(signer.sign(sa.private_key));
  const assertion = `${unsigned}.${signature}`;

  const res = await fetch(sa.token_uri || 'https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });

  if (!res.ok) {
    throw new Error(`OAuth token failed: ${await res.text()}`);
  }

  const json = await res.json();
  return json.access_token;
}

async function sendReminderPush(tokens, title, body, bookingId) {
  const sa = getServiceAccount();
  if (!sa || !Array.isArray(tokens) || tokens.length === 0) {
    return { sent: 0, skipped: true };
  }

  const accessToken = await getFcmAccessToken(sa);
  const projectId = sa.project_id || 'krp-play';
  let sent = 0;

  for (const token of tokens) {
    if (!token) continue;
    const res = await fetch(
      `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
      {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${accessToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          message: {
            token,
            notification: { title, body },
            data: {
              kind: 'reminder_30m',
              booking_id: String(bookingId),
            },
          },
        }),
      }
    );

    if (res.ok) {
      sent += 1;
    } else {
      console.warn('[ReminderService] FCM send failed:', res.status, await res.text());
    }
  }

  return { sent, skipped: false };
}

async function sendReminderEmail({ to, studentName, facilityName, sessionTime }) {
  const apiKey = process.env.RESEND_API_KEY;
  const from = process.env.RESEND_FROM_EMAIL || 'KRP PLAY <onboarding@resend.dev>';
  if (!apiKey || !to) {
    return { sent: false, skipped: true };
  }

  const res = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${apiKey}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      from,
      to: [to],
      subject: `Reminder: ${facilityName} starts in ${REMINDER_LEAD_MINUTES} minute${REMINDER_LEAD_MINUTES === 1 ? '' : 's'}`,
      html: `
        <p>Hi ${studentName || 'Student'},</p>
        <p>This is a friendly reminder that your booking for <strong>${facilityName}</strong> starts in ${REMINDER_LEAD_MINUTES} minute${REMINDER_LEAD_MINUTES === 1 ? '' : 's'} (${sessionTime}).</p>
        <p>Please bring your UTM matric card or digital matric proof and wear proper sports attire.</p>
        <p>— KRP PLAY</p>
      `,
    }),
  });

  if (!res.ok) {
    console.warn('[ReminderService] Resend email failed:', res.status, await res.text());
    return { sent: false, skipped: false };
  }

  return { sent: true, skipped: false };
}

async function processBookingReminder({
  supabase,
  booking,
  studentEmail,
  studentName,
  facilityName,
  sessionTime,
  tokens = [],
}) {
  // 1. 发送前再次查数据库，确认这笔 booking 还没有被取消或退款
  const { data: latestBooking, error: checkError } = await supabase
    .from('bookings')
    .select('id, status')
    .eq('id', booking.id)
    .maybeSingle();

  if (checkError) {
    console.warn('[ReminderService] Failed to verify booking status:', checkError.message);
    return { skipped: true, reason: 'status_check_failed', push: { sent: 0 }, email: { sent: false } };
  }

  const currentStatus = String(latestBooking?.status || '').toLowerCase();
  const blockedStatuses = new Set(['cancelled', 'canceled', 'refunded', 'rejected', 'expired']);
  if (!latestBooking || blockedStatuses.has(currentStatus)) {
    console.log(`[ReminderService] Skipped reminder for booking ${booking.id} (status=${currentStatus || 'missing'})`);
    return { skipped: true, reason: currentStatus || 'missing', push: { sent: 0 }, email: { sent: false } };
  }

  // 2. 确认仍然有效后，再插入 notifications 并发送推送/邮件
  const { error: insertError } = await supabase
    .from('notifications')
    .insert({
      booking_id: booking.id,
      user_id: booking.user_id,
      notification_type: 'reminder_30m',
      title: `Session starting in ${REMINDER_LEAD_MINUTES} min`,
      message: `${facilityName} (${sessionTime})`,
      is_read: false,
    });

  if (insertError) {
    // Unique constraint violation means this reminder was already sent
    if (insertError.code === '23505') {
      return { duplicate: true, push: { sent: 0 }, email: { sent: false } };
    }
    throw insertError;
  }

  const title = `Upcoming Booking in ${REMINDER_LEAD_MINUTES} Minute${REMINDER_LEAD_MINUTES === 1 ? '' : 's'}`;
  const body = `Your ${facilityName} session starts at ${sessionTime}.`;

  let pushResult = { sent: 0, skipped: true };
  try {
    pushResult = await sendReminderPush(tokens, title, body, booking.id);
  } catch (err) {
    console.error('[ReminderService] Push error:', err.message);
  }

  let emailResult = { sent: false, skipped: true };
  if (pushResult.sent === 0) {
    try {
      emailResult = await sendReminderEmail({
        to: studentEmail,
        studentName,
        facilityName,
        sessionTime,
      });
    } catch (err) {
      console.error('[ReminderService] Email fallback error:', err.message);
    }
  }

  return { duplicate: false, push: pushResult, email: emailResult };
}

module.exports = {
  getServiceAccount,
  getFcmAccessToken,
  sendReminderPush,
  sendReminderEmail,
  processBookingReminder,
};