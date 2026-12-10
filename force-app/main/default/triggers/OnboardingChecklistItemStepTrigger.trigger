/**
 * Keeps each item's step counts (and step-driven status) right on every edit path.
 */
trigger OnboardingChecklistItemStepTrigger on Checklist_Item_Step__c (after insert, after update, after delete, after undelete) {
    Set<Id> itemIds = new Set<Id>();
    if (Trigger.isDelete) {
        for (Checklist_Item_Step__c s : Trigger.old) itemIds.add(s.Checklist_Item__c);
    } else {
        for (Checklist_Item_Step__c s : Trigger.new) {
            if (Trigger.isUpdate && Trigger.oldMap.get(s.Id).Status__c == s.Status__c) continue;
            itemIds.add(s.Checklist_Item__c);
        }
    }
    OnboardingProgressService.recalcItems(itemIds);
}
