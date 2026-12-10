@isTest
private class OnboardingPhase3Test {

    private static final String MOBILE = '+15551230000';

    @TestSetup
    static void setup() {
        Account a = new Account(Name = 'Lakeside Regional Holdings');
        insert a;
        Contact c = new Contact(LastName = 'Doe', Email = 'client@example.com', AccountId = a.Id,
                                MobilePhone = MOBILE, Onboarding_SMS_Opt_In__c = true);
        insert c;

        Checklist__c cl = new Checklist__c(
            Account__c = a.Id, Contact__c = c.Id,
            Checklist_Type__c = 'Onboarding', Status__c = 'In Progress',
            Dashboard_Config_Name__c = 'Citi',
            Legal_Entity_Name__c = 'Lakeside Regional Holdings, Inc.'
        );
        insert cl;

        insert new List<Checklist_Item__c>{
            new Checklist_Item__c(Checklist__c = cl.Id, Title__c = 'Overdue Item', Sequence__c = 1,
                Status__c = 'Not Started', Required__c = true, Visible_In_Portal__c = true,
                Due_Date__c = Date.today().addDays(-5), Reminder_Channel__c = 'Email', Reminder_Count__c = 2),
            new Checklist_Item__c(Checklist__c = cl.Id, Title__c = 'Due Soon Item', Sequence__c = 2,
                Status__c = 'Not Started', Required__c = true, Visible_In_Portal__c = true,
                Due_Date__c = Date.today().addDays(1), Reminder_Channel__c = 'Slack'),
            // reminded 1 hour ago -> inside the 2-day quiet window -> must be suppressed
            new Checklist_Item__c(Checklist__c = cl.Id, Title__c = 'Recently Reminded', Sequence__c = 3,
                Status__c = 'Not Started', Required__c = true, Visible_In_Portal__c = true,
                Due_Date__c = Date.today().addDays(-3), Reminder_Channel__c = 'Email',
                Reminder_Count__c = 5, Last_Reminder_Date__c = System.now().addHours(-1)),
            new Checklist_Item__c(Checklist__c = cl.Id, Title__c = 'SMS Item', Sequence__c = 4,
                Status__c = 'Not Started', Required__c = true, Visible_In_Portal__c = true,
                Due_Date__c = Date.today().addDays(-1), Reminder_Channel__c = 'SMS')
        };
    }

    /** Runs one batch chunk synchronously so limits and logs can be checked in this transaction. */
    private static List<Checklist_Item__c> runChunk() {
        OnboardingReminderBatch b = new OnboardingReminderBatch();
        Database.QueryLocatorIterator it = b.start(null).iterator();
        List<Checklist_Item__c> scope = new List<Checklist_Item__c>();
        while (it.hasNext()) scope.add((Checklist_Item__c) it.next());
        b.execute(null, scope);
        return scope;
    }

    private static Notification_Log__c logFor(String title, String channel) {
        return [SELECT Status__c, Recipient__c, Message__c FROM Notification_Log__c
                WHERE Checklist_Item__r.Title__c = :title AND Channel__c = :channel LIMIT 1];
    }

    @isTest
    static void testReminderBatch() {
        Test.startTest();
        Database.executeBatch(new OnboardingReminderBatch(), 50);
        Test.stopTest();
        System.assert([SELECT COUNT() FROM Notification_Log__c] > 0, 'Logs should be created');
        System.assertEquals(0, [SELECT COUNT() FROM Notification_Log__c WHERE Status__c = 'Queued'],
            'Every queued email must be settled to Sent or Failed before logs are saved');
    }

    @isTest
    static void testManyEmailsUseOneSendCall() {
        // More than 10 email reminders in one chunk used to mean more than 10 sendEmail calls,
        // which breaks the per-transaction limit. They must now go out in a single call.
        Checklist__c cl = [SELECT Id FROM Checklist__c LIMIT 1];
        List<Checklist_Item__c> many = new List<Checklist_Item__c>();
        for (Integer i = 0; i < 12; i++) {
            many.add(new Checklist_Item__c(Checklist__c = cl.Id, Title__c = 'Bulk ' + i, Sequence__c = 10 + i,
                Status__c = 'Not Started', Required__c = true, Visible_In_Portal__c = true,
                Due_Date__c = Date.today().addDays(-2), Reminder_Channel__c = 'Email'));
        }
        insert many;

        Test.startTest();
        List<Checklist_Item__c> scope = runChunk();
        Integer sendCalls = Limits.getEmailInvocations();
        Test.stopTest();

        System.assert(scope.size() >= 13, 'Chunk should hold more than 10 email reminders');
        System.assert(sendCalls <= 1, 'All emails in a chunk must use one sendEmail call, used ' + sendCalls);
        System.assertEquals(12, [SELECT COUNT() FROM Notification_Log__c
                                 WHERE Checklist_Item__r.Title__c LIKE 'Bulk %' AND Status__c IN ('Sent', 'Failed')]);
    }

    @isTest
    static void testSmsGoesToMobileWithConsent() {
        Test.startTest();
        runChunk();
        Test.stopTest();
        Notification_Log__c log = logFor('SMS Item', 'SMS');
        System.assertEquals(MOBILE, log.Recipient__c, 'SMS must target the mobile number, not the email address');
        System.assertEquals('Simulated', log.Status__c, 'No SMS endpoint configured in tests');
    }

    @isTest
    static void testSmsRealCalloutUsesMobile() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        OnboardingNotifier.setSmsEndpointForTest('https://sms.example.com/send');
        Test.startTest();
        runChunk();
        Test.stopTest();
        System.assertEquals('Sent', logFor('SMS Item', 'SMS').Status__c);
    }

    @isTest
    static void testSmsSkippedWithoutConsent() {
        Contact c = [SELECT Id FROM Contact LIMIT 1];
        c.Onboarding_SMS_Opt_In__c = false;
        update c;
        Test.startTest();
        runChunk();
        Test.stopTest();
        Notification_Log__c log = logFor('SMS Item', 'SMS');
        System.assertEquals('Skipped', log.Status__c, 'No consent means no SMS');
        System.assert(log.Message__c.contains('No SMS consent'), 'The reason should be logged');
    }

    @isTest
    static void testEmailSkippedWhenOptedOut() {
        Contact c = [SELECT Id FROM Contact LIMIT 1];
        c.HasOptedOutOfEmail = true;
        update c;
        Test.startTest();
        runChunk();
        Integer sendCalls = Limits.getEmailInvocations();
        Test.stopTest();
        System.assertEquals('Skipped', logFor('Overdue Item', 'Email').Status__c);
        System.assertEquals(0, sendCalls, 'Nothing should be emailed to an opted-out contact');
    }

    @isTest
    static void testQuietPeriodSuppresses() {
        Test.startTest();
        runChunk();
        Test.stopTest();
        Checklist_Item__c recent = [SELECT Reminder_Count__c FROM Checklist_Item__c WHERE Title__c = 'Recently Reminded' LIMIT 1];
        System.assertEquals(5, recent.Reminder_Count__c, 'Item reminded within the quiet window must not be re-reminded');
    }

    @isTest
    static void testEscalationCounters() {
        Test.startTest();
        runChunk();
        Test.stopTest();
        Checklist_Item__c overdue = [SELECT Reminder_Count__c, Escalation_Level__c, Last_Reminder_Date__c
                                     FROM Checklist_Item__c WHERE Title__c = 'Overdue Item' LIMIT 1];
        System.assertEquals(3, overdue.Reminder_Count__c, 'Reminder count should increment');
        System.assertEquals(2, overdue.Escalation_Level__c, 'Overdue item with 2 prior reminders should escalate');
        System.assertNotEquals(null, overdue.Last_Reminder_Date__c);
        System.assertEquals('Sent', logFor('Overdue Item', 'In-App').Status__c, 'Escalation should notify in-app');
    }

    @isTest
    static void testScheduler() {
        Test.startTest();
        String jobId = OnboardingReminderScheduler.scheduleDaily();
        Test.stopTest();
        System.assertNotEquals(null, jobId, 'Scheduler should return a job id');
    }

    @isTest
    static void testNotifierDirectChannels() {
        Checklist_Item__c it = [SELECT Id, Title__c FROM Checklist_Item__c LIMIT 1];
        Test.startTest();
        OnboardingNotifier.Outcome email   = OnboardingNotifier.dispatch(it, 'Email', 's', 'b', 'x@example.com');
        OnboardingNotifier.Outcome noAddr  = OnboardingNotifier.dispatch(it, 'Email', 's', 'b', null);
        OnboardingNotifier.Outcome inapp   = OnboardingNotifier.dispatch(it, 'In-App', 's', 'b', null);
        OnboardingNotifier.Outcome slack   = OnboardingNotifier.dispatch(it, 'Slack', 's', 'b', null);
        OnboardingNotifier.Outcome unknown = OnboardingNotifier.dispatch(it, 'Fax', 's', 'b', null);
        insert new List<Notification_Log__c>{ email.logRecord, noAddr.logRecord, inapp.logRecord, slack.logRecord, unknown.logRecord };
        Test.stopTest();
        System.assert(email.status == 'Sent' || email.status == 'Failed', 'Immediate email is sent or fails, never queued');
        System.assertEquals('Simulated', noAddr.status);
        System.assertEquals('Sent', inapp.status);
        System.assertEquals('Simulated', slack.status, 'Slack config is disabled by default');
        System.assertEquals('Failed', unknown.status);
    }

    @isTest
    static void testNotifierSlackRealCallout() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        OnboardingNotifier.setSlackWebhookForTest('https://hooks.slack.com/services/TEST');
        Checklist_Item__c it = [SELECT Id, Title__c FROM Checklist_Item__c LIMIT 1];
        Test.startTest();
        OnboardingNotifier.Outcome o = OnboardingNotifier.dispatch(it, 'Slack', 'Subject', 'Body', null);
        insert o.logRecord;
        Test.stopTest();
        System.assertEquals('Sent', o.status, 'Mocked Slack callout should report Sent');
    }

    @isTest
    static void testDocGenerator() {
        Checklist__c cl = [SELECT Id FROM Checklist__c LIMIT 1];
        Test.startTest();
        OnboardingDocGenerator.Result r = OnboardingDocGenerator.run(cl.Id, 'client@example.com');
        OnboardingDocGenerator.Request req = new OnboardingDocGenerator.Request();
        req.checklistId = cl.Id;
        OnboardingDocGenerator.generate(new List<OnboardingDocGenerator.Request>{ req });
        Test.stopTest();
        System.assertNotEquals(null, r.contentVersionId, 'A file should be created');
    }

    @isTest
    static void testDesignDocController() {
        Checklist__c cl = [SELECT Id FROM Checklist__c LIMIT 1];
        PageReference p = Page.OnboardingDesignDoc;
        p.getParameters().put('id', cl.Id);
        Test.setCurrentPage(p);
        Test.startTest();
        OnboardingDesignDocController withId = new OnboardingDesignDocController();
        Test.setCurrentPage(Page.OnboardingDesignDoc);
        OnboardingDesignDocController withoutId = new OnboardingDesignDocController();
        Test.stopTest();
        System.assertNotEquals(null, withId.checklist, 'Checklist should load from the id parameter');
        System.assertEquals(4, withId.items.size(), 'All items should be listed in the document');
        System.assertEquals(null, withoutId.checklist, 'No id means an empty document, not an error');
        System.assertEquals(0, withoutId.items.size());
    }

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('ok');
            return res;
        }
    }
}
