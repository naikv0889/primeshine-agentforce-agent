// PrimeShine sample data for the Developer Edition org.
// Run once: Developer Console > Debug > Open Execute Anonymous Window > paste > Execute.
//
// Prices are PrimeShine price book v1 (decided 2026-11-30 in the Sheen project,
// data/price_book_v1.yaml). Check them before you run this; change any number here
// if your real prices differ. The ZIP lists are SAMPLES: replace them with your
// real Zone 1 (Forsyth County) and Zone 2 ZIPs. Use made-up customer names only.

if ([SELECT COUNT() FROM Product2 WHERE ProductCode = 'EXPRESS_EXTERIOR'] > 0) {
    System.debug('PrimeShine sample data is already loaded. Nothing to do.');
} else {
    Id standardPricebookId = [SELECT Id FROM Pricebook2 WHERE IsStandard = true LIMIT 1].Id;

    // Name, code, family, small price, minutes (small), interior part $, interior minutes
    List<List<Object>> rows = new List<List<Object>>{
        new List<Object>{ 'Express Exterior', 'EXPRESS_EXTERIOR', 'Package', 55, 60, 0, 0 },
        new List<Object>{ 'Express Interior', 'EXPRESS_INTERIOR', 'Package', 55, 60, 55, 60 },
        new List<Object>{ 'Complete Exterior', 'COMPLETE_EXTERIOR', 'Package', 115, 120, 0, 0 },
        new List<Object>{ 'Complete Interior', 'COMPLETE_INTERIOR', 'Package', 150, 180, 150, 180 },
        new List<Object>{ 'Complete Vehicle Detail', 'COMPLETE_VEHICLE', 'Package', 250, 300, 150, 180 },
        new List<Object>{ 'Engine Bay Detail', 'ENGINE_BAY', 'Add-on', 40, null, null, null },
        new List<Object>{ 'Headlight Restoration (pair)', 'HEADLIGHTS', 'Add-on', 60, null, null, null },
        new List<Object>{ 'Odor Removal (ozone)', 'ODOR_OZONE', 'Add-on', 55, null, null, null },
        new List<Object>{ 'Pet Hair Removal - Small', 'PET_HAIR_SMALL', 'Add-on', 30, null, null, null },
        new List<Object>{ 'Pet Hair Removal - Medium', 'PET_HAIR_MEDIUM', 'Add-on', 35, null, null, null },
        new List<Object>{ 'Pet Hair Removal - Large', 'PET_HAIR_LARGE', 'Add-on', 40, null, null, null }
    };

    List<Product2> products = new List<Product2>();
    for (List<Object> row : rows) {
        products.add(new Product2(
            Name = (String) row[0],
            ProductCode = (String) row[1],
            Family = (String) row[2],
            IsActive = true,
            Duration_Minutes__c = (Integer) row[4],
            Interior_Portion__c = (Integer) row[5],
            Interior_Minutes__c = (Integer) row[6]
        ));
    }
    insert products;

    List<PricebookEntry> entries = new List<PricebookEntry>();
    for (Integer i = 0; i < products.size(); i++) {
        entries.add(new PricebookEntry(
            Pricebook2Id = standardPricebookId,
            Product2Id = products[i].Id,
            UnitPrice = (Integer) rows[i][3],
            IsActive = true
        ));
    }
    insert entries;

    // SAMPLE ZIPs. Zone 1 = Forsyth County (no travel fee). Zone 2 = neighboring ZIPs ($15).
    List<Service_Zone__c> zones = new List<Service_Zone__c>();
    for (String zipCode : new List<String>{ '30028', '30040', '30041' }) {
        zones.add(new Service_Zone__c(Name = zipCode, Zone__c = 1, Travel_Fee__c = 0));
    }
    for (String zipCode : new List<String>{ '30024', '30097', '30022' }) {
        zones.add(new Service_Zone__c(Name = zipCode, Zone__c = 2, Travel_Fee__c = 15));
    }
    insert zones;

    // One existing job, so you can test the overlap rule: a Saturday 7-13 days out, 10:00-13:00 Eastern.
    // format('u') is the day of the week, 1 = Monday ... 7 = Sunday, whatever your locale.
    Integer dayOfWeek = Integer.valueOf(Datetime.newInstance(Date.today(), Time.newInstance(12, 0, 0, 0)).format('u'));
    Date saturday = Date.today().addDays(Math.mod(13 - dayOfWeek, 7) + 7);
    Datetime startAt = RequestDetailBooking.parseStart(String.valueOf(saturday) + ' 10:00');
    insert new Booking_Request__c(
        Customer_Name__c = 'Sample Client',
        ZIP_Code__c = '30040',
        Requested_Start__c = startAt,
        Requested_End__c = startAt.addHours(3),
        Quoted_Total__c = 150,
        Deposit__c = 0,
        Quote_Breakdown__c = 'Sample job loaded by seed-data.apex',
        Status__c = 'Confirmed'
    );

    System.debug('Loaded ' + products.size() + ' products, ' + zones.size() + ' ZIPs, and a sample job on '
        + startAt.format('EEEE yyyy-MM-dd', 'America/New_York') + ' 10:00-13:00 Eastern.');
}
