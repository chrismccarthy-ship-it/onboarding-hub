/**
 * OnboardingAgentComplete
 * Invocable action so an Agentforce Service Agent can complete a checklist item.
 * Lives in its own class because Apex allows only one @InvocableMethod per class.
 * The permission check is in OnboardingDashboardController.completeItem: an agent acting for
 * a client can complete portal-visible items only.
 */
public with sharing class OnboardingAgentComplete {

    public class CompleteRequest {
        @InvocableVariable(label='Checklist Item Id' required=true)
        public Id itemId;
    }

    public class CompleteResponse {
        @InvocableVariable(label='Result') public String result;
    }

    @InvocableMethod(label='Complete Onboarding Item' description='Marks a checklist item as completed.')
    public static List<CompleteResponse> completeItem(List<CompleteRequest> requests) {
        List<CompleteResponse> responses = new List<CompleteResponse>();
        for (CompleteRequest req : requests) {
            CompleteResponse resp = new CompleteResponse();
            try {
                OnboardingDashboardController.completeItem(req.itemId);
                resp.result = 'Item marked complete.';
            } catch (Exception e) {
                resp.result = 'Error: ' + e.getMessage();
            }
            responses.add(resp);
        }
        return responses;
    }
}
