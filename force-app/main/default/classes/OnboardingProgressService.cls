/**
 * OnboardingProgressService — keeps the rollup numbers right on every edit path.
 * Called from the Checklist_Item_Step__c and Checklist_Item__c triggers, so the dashboard,
 * the record page, Data Loader, Flows and Agentforce all produce the same progress.
 *
 * Runs without sharing on purpose: a rollup must count every child row, including ones the
 * running user (for example a portal client) cannot see.
 */
public without sharing class OnboardingProgressService {

    /** Recount steps for these items; set the item's status when its steps say so. */
    public static void recalcItems(Set<Id> itemIds) {
        if (itemIds == null) return;
        itemIds.remove(null);
        if (itemIds.isEmpty()) return;

        Map<Id, Integer> total = new Map<Id, Integer>();
        Map<Id, Integer> done = new Map<Id, Integer>();
        for (AggregateResult ar : [
            SELECT Checklist_Item__c itemId, Status__c status, COUNT(Id) n
            FROM Checklist_Item_Step__c
            WHERE Checklist_Item__c IN :itemIds
            GROUP BY Checklist_Item__c, Status__c
        ]) {
            Id itemId = (Id) ar.get('itemId');
            Integer n = (Integer) ar.get('n');
            total.put(itemId, (total.containsKey(itemId) ? total.get(itemId) : 0) + n);
            if ((String) ar.get('status') == 'Completed') {
                done.put(itemId, (done.containsKey(itemId) ? done.get(itemId) : 0) + n);
            }
        }

        List<Checklist_Item__c> toUpdate = new List<Checklist_Item__c>();
        for (Checklist_Item__c item : [
            SELECT Id, Status__c, Completed_Date__c, Steps_Total__c, Steps_Complete__c
            FROM Checklist_Item__c
            WHERE Id IN :itemIds
        ]) {
            Integer t = total.containsKey(item.Id) ? total.get(item.Id) : 0;
            Integer d = done.containsKey(item.Id) ? done.get(item.Id) : 0;
            Boolean changed = false;

            if (item.Steps_Total__c != t)    { item.Steps_Total__c = t; changed = true; }
            if (item.Steps_Complete__c != d) { item.Steps_Complete__c = d; changed = true; }

            if (t > 0 && d == t && item.Status__c != 'Completed') {
                item.Status__c = 'Completed';
                if (item.Completed_Date__c == null) item.Completed_Date__c = System.now();
                changed = true;
            } else if (d > 0 && d < t && item.Status__c == 'Not Started') {
                item.Status__c = 'In Progress';
                changed = true;
            }
            if (changed) toUpdate.add(item);
        }
        if (!toUpdate.isEmpty()) update toUpdate;   // a status change here fires the item trigger
    }

    /** Recount items for these checklists and refresh the stored progress. */
    public static void recalcChecklists(Set<Id> checklistIds) {
        if (checklistIds == null) return;
        checklistIds.remove(null);
        if (checklistIds.isEmpty()) return;

        Map<Id, Integer> total = new Map<Id, Integer>();
        Map<Id, Integer> done = new Map<Id, Integer>();
        for (AggregateResult ar : [
            SELECT Checklist__c checklistId, Status__c status, COUNT(Id) n
            FROM Checklist_Item__c
            WHERE Checklist__c IN :checklistIds
            GROUP BY Checklist__c, Status__c
        ]) {
            Id checklistId = (Id) ar.get('checklistId');
            Integer n = (Integer) ar.get('n');
            total.put(checklistId, (total.containsKey(checklistId) ? total.get(checklistId) : 0) + n);
            if ((String) ar.get('status') == 'Completed') {
                done.put(checklistId, (done.containsKey(checklistId) ? done.get(checklistId) : 0) + n);
            }
        }

        List<Checklist__c> toUpdate = new List<Checklist__c>();
        for (Checklist__c cl : [
            SELECT Id, Status__c, Progress_Percent__c, Items_Total__c, Items_Complete__c
            FROM Checklist__c
            WHERE Id IN :checklistIds
        ]) {
            Integer t = total.containsKey(cl.Id) ? total.get(cl.Id) : 0;
            Integer d = done.containsKey(cl.Id) ? done.get(cl.Id) : 0;
            Decimal pct = (t > 0) ? (Decimal.valueOf(d) / t * 100).setScale(1) : 0;
            Boolean changed = false;

            if (cl.Items_Total__c != t)        { cl.Items_Total__c = t; changed = true; }
            if (cl.Items_Complete__c != d)     { cl.Items_Complete__c = d; changed = true; }
            if (cl.Progress_Percent__c != pct) { cl.Progress_Percent__c = pct; changed = true; }

            if (t > 0 && d == t && cl.Status__c != 'Completed') {
                cl.Status__c = 'Completed';
                changed = true;
            } else if (d > 0 && d < t && cl.Status__c == 'Not Started') {
                cl.Status__c = 'In Progress';
                changed = true;
            }
            if (changed) toUpdate.add(cl);
        }
        if (!toUpdate.isEmpty()) update toUpdate;
    }
}
