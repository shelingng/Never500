const { cancelPendingBooking, cancelBlockReason } = require('./cancel_booking');
const { hitpayRequest, reconcilePayment } = require('./hitpay');
require('dotenv').config();
const express = require('express');
const cors = require('cors');
const nodemailer = require('nodemailer');
const { createClient } = require('@supabase/supabase-js');
const { processBookingReminder,sendReminderPush, } = require('./services/sessionRemainderService');

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------
const REQUIRED_ENV = [
    'SUPABASE_URL',
    'SUPABASE_KEY',
];
const missing = REQUIRED_ENV.filter((name) => !process.env[name]);
if (missing.length) {
    console.error(`❌ Missing environment variables: ${missing.join(', ')}`);
    process.exit(1);
}

const PORT = Number(process.env.PORT) || 3000;
const hasHitpayKey = Boolean(process.env.HITPAY_API_KEY);
const hasEmail = Boolean(process.env.SMTP_USER && process.env.SMTP_PASS);
const RECONCILE_EVERY_MS = 2 * 60 * 1000; // SCRUM-80: check uncertain payments every 2 minutes
// Service-role client: bypasses RLS, so it must only ever live on this server.
const supabase = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
});

const app = express();
app.use(cors());
app.use(express.json());
app.use(express.urlencoded({ extended: true }));

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// Resolve the signed-in Supabase user from the "Authorization: Bearer <jwt>" header.
async function getUserFromRequest(req) {
    const header = req.get('authorization') || '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : null;
    if (!token) return null;
    const { data, error } = await supabase.auth.getUser(token);
    if (error || !data?.user) return null;
    return data.user;
}

const mailer = nodemailer.createTransport({
    service: 'gmail',
    auth: { user: process.env.SMTP_USER, pass: process.env.SMTP_PASS },
});

// `KRP-<uuid>` is shown to people as `KRP-3F9A2C1B`, the same as in the app.
const shortReference = (reference) => String(reference).replace(
    /^(KRP-)([0-9a-f]{8})-[0-9a-f-]{27}$/i, (_, prefix, first) => prefix + first.toUpperCase());

// SCRUM-18: email the confirmation once. Runs after the booking is confirmed,
// so a failure here never undoes the payment; it can be retried later.
async function sendConfirmationEmail(bookingId) {
    const { data: booking, error } = await supabase
        .from('bookings')
        .select(`id, user_id, booking_reference, total_amount, status, confirmation_email_sent_at,
                booking_items(price, time_slots(slot_date, start_time, facilities(name))),
                payments(status, paid_at, transaction_reference, hitpay_payment_request_id)`)
        .eq('id', bookingId)
        .maybeSingle();
    if (error) throw error;
    if (!booking || booking.status !== 'confirmed') return 'not_confirmed';
    if (booking.confirmation_email_sent_at) return 'already_sent';

    const { data: userData, error: userError } = await supabase.auth.admin.getUserById(booking.user_id);
    if (userError || !userData?.user?.email) throw userError || new Error('User has no email');

    const sessions = (booking.booking_items || [])
        .map((item) => item.time_slots)
        .filter(Boolean)
        .sort((a, b) => `${a.slot_date} ${a.start_time}`.localeCompare(`${b.slot_date} ${b.start_time}`))
        .map((s) => `- ${s.facilities?.name || 'Facility'}: ${s.slot_date}, ${String(s.start_time).slice(0, 5)} (1 hour)`)
        .join('\n');
    const paid = (booking.payments || []).find((p) => p.status === 'paid');

    // Claim it first, so two running backends never send the same email twice.
    const { data: claimed, error: claimError } = await supabase
        .from('bookings')
        .update({ confirmation_email_sent_at: new Date().toISOString() })
        .eq('id', booking.id)
        .is('confirmation_email_sent_at', null)
        .select('id');
    if (claimError) throw claimError;
    if (!claimed.length) return 'already_sent';

    try {
        await mailer.sendMail({
            from: `"KRP Play" <${process.env.SMTP_USER}>`,
            to: userData.user.email,
            subject: `Booking confirmed: ${shortReference(booking.booking_reference)}`,
            text: [
                `Your booking ${shortReference(booking.booking_reference)} is confirmed.`,
                '',
                'Sessions:',
                sessions,
                '',
                `Amount paid: RM${Number(booking.total_amount).toFixed(2)}`,
                `Payment ref: ${paid?.transaction_reference || paid?.hitpay_payment_request_id || '-'}`,
                `Paid at: ${paid?.paid_at ? new Date(paid.paid_at).toLocaleString('en-MY') : '-'}`,
            ].join('\n'),
        });
    } catch (sendError) {
        // Not sent: release the claim so it can be retried.
        await supabase.from('bookings').update({ confirmation_email_sent_at: null }).eq('id', booking.id);
        throw sendError;
    }
    return 'sent';
}

// ---------------------------------------------------------------------------
// Cancel a pending payment and release the held slots immediately
// ---------------------------------------------------------------------------
app.post('/api/cancel-payment/:bookingId', async (req, res) => {
    try {
        const user = await getUserFromRequest(req);
        if (!user) return res.status(401).json({ error: 'Not signed in' });

        const { bookingId } = req.params;
        if (!bookingId) return res.status(400).json({ error: 'Missing bookingId' });

        const { data: booking, error: bookingError } = await supabase
            .from('bookings')
            .select('id, user_id, booking_reference, status')
            .eq('id', bookingId)
            .eq('user_id', user.id)
            .maybeSingle();

        if (bookingError) {
            console.error('❌ [SUPABASE ERROR]:', bookingError.message);
            return res.status(500).json({ error: 'Could not load booking' });
        }
        if (!booking) return res.status(404).json({ error: 'Booking not found' });

        if (booking.status === 'confirmed') {
            return res.status(409).json({ error: 'This booking is already paid and confirmed.' });
        }
        // 'cancelled' continues so a retry can finish an interrupted release.
        if (booking.status !== 'pending_payment' && booking.status !== 'cancelled') {
            return res.status(200).json({ cancelled: true, status: booking.status });
        }

        // Ask HitPay first, so we never cancel a booking the student already
        // paid in another tab. The Edge Function records the payment if so.
        const { data: payments, error: paymentsError } = await supabase
            .from('payments')
            .select('hitpay_payment_request_id')
            .eq('booking_id', booking.id)
            .in('status', ['pending', 'review'])
            .not('hitpay_payment_request_id', 'is', null);
        if (paymentsError) throw paymentsError;

        if (payments.length) {
            const { data: status, error: statusError } = await supabase.functions.invoke(
                'hitpay-payment-status',
                { body: { bookingId: booking.id }, headers: { Authorization: req.get('authorization') } },
            );
            if (statusError) {
                console.error('❌ [HITPAY STATUS ERROR]:', statusError.message);
                return res.status(502).json({ error: 'Could not check the payment with HitPay. Please try again.' });
            }
            const reason = cancelBlockReason(status);
            if (reason) return res.status(409).json({ error: reason, bookingStatus: status.bookingStatus });

            // Close the checkout. If this fails it still expires by itself, and
            // a late payment opens a refund.
            for (const p of hasHitpayKey ? payments : []) {
                await hitpayRequest('DELETE', p.hitpay_payment_request_id)
                    .catch((err) => console.warn('⚠️ Could not close HitPay checkout:', err.message));
            }
        }

        // Payment may have been confirmed since we read the booking above.
        const finalStatus = await cancelPendingBooking(supabase, booking.id, user.id);
        if (finalStatus === 'confirmed') {
            return res.status(409).json({
                error: 'Payment was completed while cancelling. Your booking is confirmed!',
                bookingStatus: 'confirmed',
            });
        }
        if (finalStatus !== 'cancelled') {
            return res.status(200).json({ cancelled: true, status: finalStatus });
        }

        console.log(`🚫 Student ${user.id} cancelled pending booking ${booking.booking_reference} (${booking.id}).`);
        return res.status(200).json({ cancelled: true, status: 'cancelled' });
    } catch (error) {
        console.error('❌ [CANCEL PAYMENT ERROR]:', error.message);
        return res.status(500).json({ error: 'Could not cancel payment' });
    }
});

// SCRUM-18: retry a confirmation email that failed earlier.
app.post('/api/resend-confirmation/:bookingId', async (req, res) => {
    const user = await getUserFromRequest(req);
    if (!user) return res.status(401).json({ error: 'Not signed in' });

    const { data: booking } = await supabase
        .from('bookings')
        .select('id')
        .eq('id', req.params.bookingId)
        .eq('user_id', user.id)
        .maybeSingle();
    if (!booking) return res.status(404).json({ error: 'Booking not found' });

    try {
        res.json({ result: await sendConfirmationEmail(booking.id) });
    } catch (err) {
        console.error('❌ [EMAIL ERROR]:', err.message);
        res.status(502).json({ error: 'Email could not be sent. Try again later.' });
    }
});

// ---------------------------------------------------------------------------
// SCRUM-80: resolve pending, expired and late-success payments
// ---------------------------------------------------------------------------
// Webhooks can be lost, so we also ask HitPay directly. HitPay's own record is
// the evidence; the app's word is never used.
let reconciling = false;

async function reconcilePayments() {
    if (reconciling) return; // the previous run is still going
    reconciling = true;
    try {
        // 1. Release holds whose 10 minutes are over.
        const { data: released, error: expireError } = await supabase.rpc('expire_unpaid_bookings');
        if (expireError) throw expireError;
        if (released) console.log(`⏰ Released ${released} expired hold(s).`);

        // 2. Check every HitPay payment we still think is unpaid (last 2 days).
        if (hasHitpayKey) await reconcileHitpay();

        // 3. Email students whose HitPay payment was confirmed (SCRUM-18).
        if (hasEmail) await emailNewConfirmations();
    } catch (err) {
        console.error('❌ [RECONCILE ERROR]:', err.message);
    } finally {
        reconciling = false;
    }
}

async function reconcileHitpay() {
    const since = new Date(Date.now() - 2 * 24 * 60 * 60 * 1000).toISOString();
    const { data: pending, error } = await supabase
        .from('payments')
        .select('hitpay_payment_request_id, bookings(status)')
        .eq('payment_gateway', 'hitpay')
        .eq('status', 'pending')
        .not('hitpay_payment_request_id', 'is', null)
        .gte('created_at', since);
    if (error) throw error;

    for (const p of pending) {
        try {
            const result = await reconcilePayment(supabase, p);
            if (result !== 'pending') console.log(`🔎 HitPay ${p.hitpay_payment_request_id}: ${result}`);
        } catch (err) {
            console.error(`❌ [RECONCILE] HitPay ${p.hitpay_payment_request_id}:`, err.message);
        }
    }
}

// The webhook runs in Supabase and cannot send email, so it is done here.
// Only payments from the last day, so old bookings are never emailed.
async function emailNewConfirmations() {
    const since = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
    const { data: paid, error } = await supabase
        .from('payments')
        .select('booking_id, bookings!inner(status, confirmation_email_sent_at)')
        .eq('payment_gateway', 'hitpay')
        .eq('status', 'paid')
        .gte('paid_at', since)
        .eq('bookings.status', 'confirmed')
        .is('bookings.confirmation_email_sent_at', null);
    if (error) throw error;

    for (const p of paid) {
        try {
            console.log(`📧 Confirmation email for ${p.booking_id}: ${await sendConfirmationEmail(p.booking_id)}`);
        } catch (err) {
            console.error(`❌ [EMAIL ERROR] booking ${p.booking_id}:`, err.message);
        }
    }
}

const REMINDER_CHECK_EVERY_MS = 60 * 1000; // 每 1 分钟检查一次
const REMINDER_LEAD_MINUTES = Number(process.env.REMINDER_LEAD_MINUTES || 30);
let checkingReminders = false;

async function sendBookingConfirmedNotification(booking) {
    // 1. 防止重复发送：检查该订单是否已经发过 booking_confirmed
    const { data: existing, error: checkErr } = await supabase
        .from('notifications')
        .select('id')
        .eq('booking_id', booking.id)
        .eq('notification_type', 'booking')
        .maybeSingle();

    if (checkErr) {
        console.error('❌ [CONFIRMED CHECK ERROR]:', checkErr.message);
        return;
    }
    if (existing) return;

    // 2. 整理场地名称和时间
    const firstSlot = (booking.booking_items || [])
        .map((i) => i.time_slots)
        .filter(Boolean)
        .sort((a, b) =>
            `${a.slot_date} ${a.start_time}`.localeCompare(`${b.slot_date} ${b.start_time}`)
        )[0];

    const facilityName = firstSlot?.facilities?.name || 'Facility';
    const sessionTime = firstSlot
        ? `${firstSlot.slot_date} ${String(firstSlot.start_time).slice(0, 5)}`
        : '';

    const title = 'Booking Confirmed!';
    const message = `Your booking ${shortReference(booking.booking_reference)} for ${facilityName} (${sessionTime}) is confirmed.`;

    // 3. 写入 Supabase public.notifications 表
    const { error: insertErr } = await supabase.from('notifications').insert({
        booking_id: booking.id,
        user_id: booking.user_id,
        notification_type: 'booking',
        title,
        message,
        is_read: false,
    });
    if (insertErr) {
        console.error('❌ [CONFIRMED INSERT ERROR]:', insertErr.message);
        return;
    }

    // 4. 从 admin19_devices 查询最新的 FCM token
    const { data: devices, error: devErr } = await supabase
        .from('admin19_devices')
        .select('token')
        .eq('owner_id', booking.user_id);

    if (devErr) {
        console.error('❌ [CONFIRMED DEVICES ERROR]:', devErr.message);
        return;
    }
    const tokens = (devices || []).map((d) => d.token).filter(Boolean);

    // 5. 发送 FCM 推送
    let pushed = 0;
    if (tokens.length > 0 && typeof sendReminderPush === 'function') {
    const pushResult = await sendReminderPush(tokens, title, message);
    console.log(`✅ Confirmed notification sent for ${booking.booking_reference}:`, pushResult);
} else {
    console.log(`⚠️ Confirmed notification saved (no FCM token) for ${booking.booking_reference}`);
}
}

async function checkUpcomingReminders() {
    if (checkingReminders) return;
    checkingReminders = true;
    try {
        const now = Date.now();
        // 查出未来 (REMINDER_LEAD_MINUTES + 1) 分钟内即将开始的已确认订单
        const { data: bookings, error } = await supabase
            .from('bookings')
            .select('id, user_id, booking_reference, status, booking_items(time_slots(slot_date, start_time, facilities(name)))')
            .eq('status', 'confirmed');
        if (error) throw error;

        console.log(`🔍 [Reminder] Found ${(bookings || []).length} confirmed booking(s)`);

        for (const booking of bookings || []) {
            const firstSlot = (booking.booking_items || [])
                .map((i) => i.time_slots)
                .filter(Boolean)
                .sort((a, b) => `${a.slot_date} ${a.start_time}`.localeCompare(`${b.slot_date} ${b.start_time}`))[0];
            if (!firstSlot) {
                console.log(`   - ${booking.booking_reference}: skipped (no time_slots)`);
                continue;
            }

            // 按马来西亚时间 (+08:00) 解析开场时间
            const startMs = new Date(`${firstSlot.slot_date}T${firstSlot.start_time}+08:00`).getTime();
            const minutesUntil = (startMs - now) / 60000;
            console.log(`   - ${booking.booking_reference}: ${firstSlot.slot_date} ${firstSlot.start_time} (in ${minutesUntil.toFixed(1)} min)`);
            if (minutesUntil > 0) {
                await sendBookingConfirmedNotification(booking);
            }

            if (minutesUntil > 0 && minutesUntil <= REMINDER_LEAD_MINUTES) {
                const { data: devices, error: devErr } = await supabase
                    .from('admin19_devices')
                    .select('token')
                    .eq('owner_id', booking.user_id);
            if (devErr) console.error('❌ [DEVICES ERROR]:', devErr.message);
            const tokens = (devices || []).map((d) => d.token).filter(Boolean);
            console.log(`   - user ${booking.user_id} has ${tokens.length} FCM token(s)`);

                const { data: userData } = await supabase.auth.admin.getUserById(booking.user_id);
                const studentEmail = userData?.user?.email || null;
                const studentName = userData?.user?.user_metadata?.full_name || 'Student';
                const facilityName = firstSlot.facilities?.name || 'Facility';
                const sessionTime = `${firstSlot.slot_date} ${String(firstSlot.start_time).slice(0, 5)}`;

                const result = await processBookingReminder({
                    supabase,
                    booking,
                    studentEmail,
                    studentName,
                    facilityName,
                    sessionTime,
                    tokens,
                });

                if (!result.duplicate) {
                    console.log(`🔔 Reminder processed for ${booking.booking_reference}: push=${result.push.sent}`);
                }
            }
        }
    } catch (err) {
        console.error('❌ [REMINDER ERROR]:', err.message);
    } finally {
        checkingReminders = false;
    }
}

app.get('/health', (_req, res) => res.json({ ok: true }));

app.listen(PORT, () => {
    console.log(`🚀 Booking backend listening on port ${PORT}`);
    if (!hasHitpayKey) console.warn('⚠️ HITPAY_API_KEY is not set: payments with a lost webhook will not be recovered.');
    if (!hasEmail) console.warn('⚠️ SMTP_USER / SMTP_PASS are not set: confirmation emails will not be sent.');
    reconcilePayments(); // once at start-up, then every 2 minutes
    setInterval(reconcilePayments, RECONCILE_EVERY_MS);
    checkUpcomingReminders(); 
    setInterval(checkUpcomingReminders, REMINDER_CHECK_EVERY_MS);
});
