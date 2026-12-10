/**
 * OnboardingNotifier — Phase 3 channel router.
 *
 * Email and in-app bell send for real. Slack and SMS perform a real HTTP callout when
 * the matching Onboarding_Channel_Config__mdt record is Enabled and has an Endpoint
 * (plus a Remote Site Setting / Named Credential for the host); otherwise they record
 * 'Simulated'. In tests, the @TestVisible overrides take precedence over the config.
 *
 * dispatch() performs the send and RETURNS an unsaved Notification_Log__c in the Outcome.
 * The CALLER inserts the logs — this keeps every HTTP callout before any DML, which the
 * reminder batch relies on (you cannot call out after DML in the same transaction).
 */
public with sharing class OnboardingNotifier {

    // ---- Test-only overrides (production endpoints live in Onboarding_Channel_Config__mdt) ----
    @TestVisible private static String SLACK_WEBHOOK = null;
    @TestVisible private static String SMS_ENDPOINT  = null;
    @TestVisible private static void setSlackWebhookForTest(String url) { SLACK_WEBHOOK = url; }
    @TestVisible private static void setSmsEndpointForTest(String url)  { SMS_ENDPOINT = url; }

    private static Map<String, Onboarding_Channel_Config__mdt> CONFIG;

    // Email batching. Apex allows only 10 Messaging.sendEmail calls per transaction, so a bulk
    // caller (the reminder batch) calls beginEmailBatch(), dispatches, then flushEmails():
    // every queued message goes out in ONE call.
    private static Boolean deferEmail = false;
    private static List<Messaging.SingleEmailMessage> pendingEmails = new List<Messaging.SingleEmailMessage>();
    private static List<Outcome> pendingOutcomes = new List<Outcome>();

    public class Outcome {
        public String channel;
        public String status;                 // Sent | Simulated | Failed | Skipped (Queued until flushEmails)
        public String detail;
        public Notification_Log__c logRecord;  // unsaved — caller inserts
    }

    /** Convenience overload: no explicit in-app recipients (defaults to the running user). */
    public static Outcome dispatch(Checklist_Item__c item, String channel,
                                   String subject, String message, String recipient) {
        return dispatch(item, channel, subject, message, recipient, null);
    }

    /** Send on one channel and build (not insert) the log record. */
    public static Outcome dispatch(Checklist_Item__c item, String channel, String subject,
                                   String message, String recipient, Set<Id> inAppUserIds) {
        Outcome o = new Outcome();
        o.channel = channel;
        try {
            if (channel == 'Email')       o.status = sendEmail(recipient, subject, message, o);
            else if (channel == 'In-App') o.status = sendInApp(item, subject, message, inAppUserIds);
            else if (channel == 'Slack')  o.status = sendSlack(subject, message);
            else if (channel == 'SMS')    o.status = sendSms(recipient, message);
            else { o.status = 'Failed'; o.detail = 'Unknown channel: ' + channel; }
        } catch (Exception e) {
            o.status = 'Failed';
            o.detail = e.getMessage();
        }
        o.logRecord = buildLog(item, channel, o.status, recipient, message, o.detail);
        return o;
    }

    /** Record a notification that was deliberately not sent (no consent, opted out, no number). */
    public static Outcome skipped(Checklist_Item__c item, String channel, String recipient,
                                  String message, String reason) {
        Outcome o = new Outcome();
        o.channel = channel;
        o.status = 'Skipped';
        o.detail = reason;
        o.logRecord = buildLog(item, channel, o.status, recipient, message, reason);
        return o;
    }

    /** Start queueing emails instead of sending them one by one. Pair with flushEmails(). */
    public static void beginEmailBatch() {
        deferEmail = true;
    }

    /** Send every queued email in one Messaging.sendEmail call and settle their outcomes. */
    public static void flushEmails() {
        deferEmail = false;
        if (pendingEmails.isEmpty()) return;
        List<String> statuses = deliver(pendingEmails);
        for (Integer i = 0; i < pendingOutcomes.size(); i++) {
            Outcome o = pendingOutcomes[i];
            o.status = statuses[i];
            if (o.logRecord != null) o.logRecord.Status__c = statuses[i];
        }
        pendingEmails.clear();
        pendingOutcomes.clear();
    }

    // ---------------- channels ----------------
    private static String sendEmail(String to, String subject, String body, Outcome o) {
        if (String.isBlank(to)) return 'Simulated';
        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        m.setToAddresses(new List<String>{ to });
        m.setSubject(subject);
        m.setPlainTextBody(body);
        m.setSaveAsActivity(false);
        if (deferEmail) {
            pendingEmails.add(m);
            pendingOutcomes.add(o);
            return 'Queued';
        }
        return deliver(new List<Messaging.SingleEmailMessage>{ m })[0];
    }

    /** One sendEmail call for the whole list; returns Sent or Failed per message, in order. */
    private static List<String> deliver(List<Messaging.SingleEmailMessage> messages) {
        List<String> statuses = new List<String>();
        try {
            Messaging.SendEmailResult[] results = Messaging.sendEmail(messages, false);
            for (Integer i = 0; i < messages.size(); i++) {
                statuses.add((results != null && i < results.size() && results[i].isSuccess()) ? 'Sent' : 'Failed');
            }
        } catch (Exception e) {
            // e.g. org email deliverability is switched off
            statuses.clear();
            for (Integer i = 0; i < messages.size(); i++) statuses.add('Failed');
        }
        return statuses;
    }

    private static String sendInApp(Checklist_Item__c item, String subject, String body, Set<Id> userIds) {
        Set<String> recipients = new Set<String>();
        if (userIds != null) {
            for (Id uid : userIds) if (uid != null) recipients.add(uid);
        }
        if (recipients.isEmpty()) recipients.add(UserInfo.getUserId());
        if (Test.isRunningTest()) return 'Sent';
        Messaging.CustomNotification n = new Messaging.CustomNotification();
        n.setTitle(subject);
        n.setBody(body);
        n.setNotificationTypeId(notificationTypeId());
        if (item != null) n.setTargetId(item.Id);
        n.send(recipients);
        return 'Sent';
    }

    private static String sendSlack(String subject, String message) {
        String endpoint = resolveEndpoint('Slack', SLACK_WEBHOOK);
        if (String.isBlank(endpoint)) return 'Simulated';
        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(new Map<String, Object>{ 'text' => subject + '\n' + message }));
        HttpResponse res = new Http().send(req);
        return (res.getStatusCode() >= 200 && res.getStatusCode() < 300) ? 'Sent' : 'Failed';
    }

    private static String sendSms(String to, String message) {
        String endpoint = resolveEndpoint('SMS', SMS_ENDPOINT);
        if (String.isBlank(endpoint) || String.isBlank(to)) return 'Simulated';
        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(new Map<String, Object>{ 'to' => to, 'message' => message }));
        HttpResponse res = new Http().send(req);
        return (res.getStatusCode() >= 200 && res.getStatusCode() < 300) ? 'Sent' : 'Failed';
    }

    // ---------------- helpers ----------------
    /** Test override wins; otherwise use the __mdt record when it is Enabled with an Endpoint. */
    private static String resolveEndpoint(String channel, String testOverride) {
        if (String.isNotBlank(testOverride)) return testOverride;
        Onboarding_Channel_Config__mdt c = config(channel);
        return (c != null && c.Enabled__c == true) ? c.Endpoint__c : null;
    }

    private static Onboarding_Channel_Config__mdt config(String developerName) {
        if (CONFIG == null) {
            CONFIG = new Map<String, Onboarding_Channel_Config__mdt>();
            for (Onboarding_Channel_Config__mdt c : Onboarding_Channel_Config__mdt.getAll().values()) {
                CONFIG.put(c.DeveloperName, c);
            }
        }
        return CONFIG.get(developerName);
    }

    private static Id notificationTypeId() {
        return [SELECT Id FROM CustomNotificationType
                WHERE DeveloperName = 'Onboarding_Alert' LIMIT 1].Id;
    }

    private static Notification_Log__c buildLog(Checklist_Item__c item, String channel, String status,
                                                String recipient, String message, String detail) {
        return new Notification_Log__c(
            Checklist_Item__c = (item != null ? item.Id : null),
            Channel__c   = channel,
            Status__c    = status,
            Recipient__c = recipient,
            Message__c   = (detail == null ? message : message + '\n[' + detail + ']'),
            Sent_Date__c = System.now()
        );
    }
}
