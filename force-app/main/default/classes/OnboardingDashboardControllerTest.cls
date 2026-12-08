@isTest
private class OnboardingDashboardControllerTest {

    @testSetup
    static void setup() {
        Dashboard_Config__c cfg = new Dashboard_Config__c(
            Name = 'Citi',
            Logo_URL__c = 'https://example.com/citi.png',
            Dashboard_Title__c = 'Citi Onboarding',
            Primary_Color__c = '#003B70',
            Secondary_Color__c = '#0066B3',
            Accent_Color__c = '#D9261C',
            Header_Section_Label__c = 'Welcome',
            Progress_Section_Label__c = 'Your Progress',
            Items_Section_Label__c = 'Your Tasks',
            Details_Section_Label__c = 'Business Details',
            Show_Header__c = true,
            Show_Progress__c = true,
            Show_Business_Details__c = true,
            Is_Internal__c = false,
            Active__c = true
        );
        insert cfg;

        Account acc = new Account(Name = 'Test Bank Client');
        insert acc;

        Checklist__c cl = new Checklist__c(
            Account__c = acc.Id,
            Checklist_Type__c = 'Onboarding',
            Client_Segment__c = 'B2B',
            Status__c = 'In Progress',
            Start_Date__c = Date.today().addDays(-10),
            Target_Completion_Date__c = Date.today().addDays(20),
            Preferred_Communication__c = 'Email',
            Dashboard_Config_Name__c = 'Citi',
            Tax_ID__c = '12-3456789'
        );
        insert cl;

        Checklist_Item__c item1 = new Checklist_Item__c(
            Checklist__c = cl.Id, Title__c = 'Provide business documents', Sequence__c = 1,
            Required__c = true, Status__c = 'Completed', Due_Date__c = Date.today().addDays(-2),
            Visible_In_Portal__c = true, Completed_Date__c = System.now(),
            Internal_Notes__c = 'Run KYC screening.'
        );
        Checklist_Item__c item2 = new Checklist_Item__c(
            Checklist__c = cl.Id, Title__c = 'SFTP integration setup', Sequence__c = 2,
            Required__c = true, Status__c = 'In Progress', Due_Date__c = Date.today().addDays(-1),
            Visible_In_Portal__c = true, Internal_Notes__c = 'Whitelist client IP.'
        );
        Checklist_Item__c item3 = new Checklist_Item__c(
            Checklist__c = cl.Id, Title__c = 'Internal compliance review', Sequence__c = 3,
            Required__c = true, Status__c = 'Not Started', Visible_In_Portal__c = false,
            Internal_Notes__c = 'INTERNAL ONLY.'
        );
        insert new List<Checklist_Item__c>{ item1, item2, item3 };

        insert new List<Checklist_Item_Step__c>{
            new Checklist_Item_Step__c(Checklist_Item__c = item2.Id, Title__c = 'Exchange SFTP keys', Sequence__c = 1, Status__c = 'Completed', Completed_Date__c = System.now()),
            new Checklist_Item_Step__c(Checklist_Item__c = item2.Id, Title__c = 'Test file transfer', Sequence__c = 2, Status__c = 'Not Started'),
            new Checklist_Item_Step__c(Checklist_Item__c = item2.Id, Title__c = 'UAT sign-off', Sequence__c = 3, Status__c = 'Not Started')
        };
    }

    // ── Audience ──────────────────────────────────────────────

    @isTest
    static void testGetDashboardInternal() {
        OnboardingDashboardController.internalOverride = true;
        Checklist__c cl = [SELECT Id FROM Checklist__c LIMIT 1];
        Test.startTest();
        OnboardingDashboardController.DashboardData data =
            OnboardingDashboardController.getDashboard(cl.Id, 'Citi', true);
        Test.stopTest();

        System.assertEquals('Citi', data.brand.configName, 'Brand should be Citi');
        System.assertEquals(3, data.items.size(), 'Internal view should see all 3 items');
        System.assertEquals(true, data.brand.isInternal, 'Internal flag should be true');
        System.assertEquals('Run KYC screening.', data.items[0].item.Internal_Notes__c, 'Internal users get notes');
    }

    @isTest
    static void testGetDashboardExternal() {
        OnboardingDashboardController.internalOverride = false;
        Checklist__c cl = [SELECT Id FROM Checklist__c LIMIT 1];
        Test.startTest();
        OnboardingDashboardController.DashboardData data =
            OnboardingDashboardController.getDashboard(cl.Id, 'Citi', false);
        Test.stopTest();

        System.assertEquals(2, data.items.size(), 'External view should hide non-portal items');
        System.assertEquals(false, data.brand.isInternal, 'External view is never internal');
        for (OnboardingDashboardController.ItemWrapper w : data.items) {
            System.assertEquals(false, w.item.isSet('Internal_Notes__c'), 'Internal notes must not be in the external payload');
        }
        System.assertEquals(false, data.checklist.isSet('Tax_ID__c'), 'Tax ID must not be in the external payload');
    }

    @isTest
    static void testExternalUserCannotRequestInternalView() {
        // The browser asks for the internal view, but the user lacks the custom permission.
        OnboardingDashboardController.internalOverride = false;
        Checklist__c cl = [SELECT Id FROM Checklist__c LIMIT 1];
        Test.startTest();
        OnboardingDashboardController.DashboardData data =
            OnboardingDashboardController.getDashboard(cl.Id, 'Citi', true);
        Test.stopTest();

        System.assertEquals(2, data.items.size(), 'Request for internal view must be ignored');
        System.assertEquals(false, data.brand.isInternal, 'Server must not grant the internal view');
        System.assertEquals(false, data.items[0].item.isSet('Internal_Notes__c'), 'No internal notes');
    }

    @isTest
    static void testExternalUserCannotCompleteInternalItem() {
        OnboardingDashboardController.internalOverride = false;
        Checklist_Item__c hidden = [SELECT Id FROM Checklist_Item__c WHERE Visible_In_Portal__c = false LIMIT 1];
        Boolean blocked = false;
        Test.startTest();
        try {
            OnboardingDashboardController.completeItem(hidden.Id);
        } catch (AuraHandledException e) {
            blocked = true;
        }
        Test.stopTest();

        System.assert(blocked, 'External user must not complete an internal-only item');
        System.assertEquals('Not Started', [SELECT Status__c FROM Checklist_Item__c WHERE Id = :hidden.Id].Status__c);
    }

    @isTest
    static void testExternalUserCanCompletePortalItem() {
        OnboardingDashboardController.internalOverride = false;
        Checklist_Item__c visible = [SELECT Id FROM Checklist_Item__c WHERE Title__c = 'SFTP integration setup' LIMIT 1];
        Test.startTest();
        OnboardingDashboardController.completeItem(visible.Id);
        Test.stopTest();
        System.assertEquals('Completed', [SELECT Status__c FROM Checklist_Item__c WHERE Id = :visible.Id].Status__c);
    }

    // ── Rollups (trigger-driven) ──────────────────────────────

    @isTest
    static void testSetupRollupsFromTriggers() {
        Checklist__c cl = [SELECT Items_Total__c, Items_Complete__c, Progress_Percent__c FROM Checklist__c LIMIT 1];
        System.assertEquals(3, cl.Items_Total__c, 'Trigger should count items on insert');
        System.assertEquals(1, cl.Items_Complete__c);
        System.assertEquals(33.3, cl.Progress_Percent__c);

        Checklist_Item__c item2 = [SELECT Steps_Total__c, Steps_Complete__c FROM Checklist_Item__c WHERE Title__c = 'SFTP integration setup'];
        System.assertEquals(3, item2.Steps_Total__c, 'Trigger should count steps on insert');
        System.assertEquals(1, item2.Steps_Complete__c);
    }

    @isTest
    static void testCompleteStepRollsUp() {
        OnboardingDashboardController.internalOverride = true;
        Checklist_Item_Step__c step = [SELECT Id, Checklist_Item__c FROM Checklist_Item_Step__c WHERE Status__c = 'Not Started' LIMIT 1];
        Test.startTest();
        OnboardingDashboardController.completeStep(step.Id);
        Test.stopTest();

        System.assertEquals('Completed', [SELECT Status__c FROM Checklist_Item_Step__c WHERE Id = :step.Id].Status__c);
        System.assertEquals(2, [SELECT Steps_Complete__c FROM Checklist_Item__c WHERE Id = :step.Checklist_Item__c].Steps_Complete__c);
    }

    @isTest
    static void testDirectEditsRollUp() {
        // Edits that bypass the controller (record page, Data Loader, Flow) must still roll up.
        List<Checklist_Item_Step__c> open = [SELECT Id, Checklist_Item__c FROM Checklist_Item_Step__c WHERE Status__c != 'Completed'];
        for (Checklist_Item_Step__c s : open) s.Status__c = 'Completed';
        Test.startTest();
        update open;
        Test.stopTest();

        Checklist_Item__c item2 = [SELECT Status__c, Steps_Complete__c, Completed_Date__c FROM Checklist_Item__c WHERE Id = :open[0].Checklist_Item__c];
        System.assertEquals(3, item2.Steps_Complete__c);
        System.assertEquals('Completed', item2.Status__c, 'All steps done should complete the item');
        System.assertNotEquals(null, item2.Completed_Date__c);

        Checklist__c cl = [SELECT Items_Complete__c, Progress_Percent__c FROM Checklist__c LIMIT 1];
        System.assertEquals(2, cl.Items_Complete__c, 'Item completion should reach the checklist');
        System.assertEquals(66.7, cl.Progress_Percent__c);
    }

    @isTest
    static void testDeleteItemRollsUp() {
        Checklist_Item__c hidden = [SELECT Id FROM Checklist_Item__c WHERE Visible_In_Portal__c = false LIMIT 1];
        Test.startTest();
        delete hidden;
        Test.stopTest();
        Checklist__c cl = [SELECT Items_Total__c, Progress_Percent__c FROM Checklist__c LIMIT 1];
        System.assertEquals(2, cl.Items_Total__c);
        System.assertEquals(50.0, cl.Progress_Percent__c);
    }

    // ── Branding and Agentforce ───────────────────────────────

    @isTest
    static void testDefaultBrandConfig() {
        OnboardingDashboardController.internalOverride = true;
        Test.startTest();
        OnboardingDashboardController.BrandConfig bc =
            OnboardingDashboardController.getBrandConfig('NonExistent', true);
        Test.stopTest();
        System.assertEquals('Default', bc.configName, 'Should fall back to Default');
    }

    @isTest
    static void testAgentActions() {
        Checklist__c cl = [SELECT Id FROM Checklist__c LIMIT 1];
        OnboardingAgentActions.StatusRequest req = new OnboardingAgentActions.StatusRequest();
        req.checklistId = cl.Id;

        Test.startTest();
        List<OnboardingAgentActions.StatusResponse> resp =
            OnboardingAgentActions.getChecklistStatus(new List<OnboardingAgentActions.StatusRequest>{ req });
        Test.stopTest();

        System.assertEquals(1, resp.size(), 'Should return one response');
        System.assertNotEquals(null, resp[0].summary, 'Summary should be populated');
    }

    @isTest
    static void testAgentCompleteItem() {
        OnboardingDashboardController.internalOverride = true;
        Checklist_Item__c item = [SELECT Id FROM Checklist_Item__c WHERE Status__c = 'Not Started' LIMIT 1];
        OnboardingAgentComplete.CompleteRequest req = new OnboardingAgentComplete.CompleteRequest();
        req.itemId = item.Id;

        Test.startTest();
        List<OnboardingAgentComplete.CompleteResponse> resp =
            OnboardingAgentComplete.completeItem(new List<OnboardingAgentComplete.CompleteRequest>{ req });
        Test.stopTest();

        System.assertEquals('Item marked complete.', resp[0].result, 'Item should complete');
    }

    @isTest
    static void testAgentCompleteBlockedForExternal() {
        OnboardingDashboardController.internalOverride = false;
        Checklist_Item__c hidden = [SELECT Id FROM Checklist_Item__c WHERE Visible_In_Portal__c = false LIMIT 1];
        OnboardingAgentComplete.CompleteRequest req = new OnboardingAgentComplete.CompleteRequest();
        req.itemId = hidden.Id;

        Test.startTest();
        List<OnboardingAgentComplete.CompleteResponse> resp =
            OnboardingAgentComplete.completeItem(new List<OnboardingAgentComplete.CompleteRequest>{ req });
        Test.stopTest();

        System.assert(resp[0].result.startsWith('Error:'), 'Agent acting for a client must not complete internal items');
    }
}
