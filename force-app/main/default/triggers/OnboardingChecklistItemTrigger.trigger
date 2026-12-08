/**
 * Keeps each checklist's item counts, progress % and status right on every edit path.
 */
trigger OnboardingChecklistItemTrigger on Checklist_Item__c (after insert, after update, after delete, after undelete) {
    Set<Id> checklistIds = new Set<Id>();
    if (Trigger.isDelete) {
        for (Checklist_Item__c i : Trigger.old) checklistIds.add(i.Checklist__c);
    } else {
        for (Checklist_Item__c i : Trigger.new) {
            if (Trigger.isUpdate && Trigger.oldMap.get(i.Id).Status__c == i.Status__c) continue;
            checklistIds.add(i.Checklist__c);
        }
    }
    OnboardingProgressService.recalcChecklists(checklistIds);
}
