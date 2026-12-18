/**
 * Tests for the PrimeShine agent actions. Each test is one rule the prompt
 * cannot break. The tests build their own price book, zones and one existing
 * booking, so they do not depend on the sample data in the org.
 */
@IsTest
private class PrimeShineAgentActionsTest {

    @TestSetup
    static void makeData() {
        List<Product2> products = new List<Product2>{
            product('Express Exterior', 'EXPRESS_EXTERIOR', 'Package', 60, 0, 0),
            product('Express Interior', 'EXPRESS_INTERIOR', 'Package', 60, 55, 60),
            product('Complete Exterior', 'COMPLETE_EXTERIOR', 'Package', 120, 0, 0),
            product('Complete Interior', 'COMPLETE_INTERIOR', 'Package', 180, 150, 180),
            product('Complete Vehicle Detail', 'COMPLETE_VEHICLE', 'Package', 300, 150, 180),
            product('Engine Bay Detail', 'ENGINE_BAY', 'Add-on', null, null, null),
            product('Headlight Restoration (pair)', 'HEADLIGHTS', 'Add-on', null, null, null),
            product('Odor Removal (ozone)', 'ODOR_OZONE', 'Add-on', null, null, null),
            product('Pet Hair Removal - Small', 'PET_HAIR_SMALL', 'Add-on', null, null, null),
            product('Pet Hair Removal - Medium', 'PET_HAIR_MEDIUM', 'Add-on', null, null, null),
            product('Pet Hair Removal - Large', 'PET_HAIR_LARGE', 'Add-on', null, null, null)
        };
        insert products;

        Map<String, Decimal> prices = new Map<String, Decimal>{
            'EXPRESS_EXTERIOR' => 55, 'EXPRESS_INTERIOR' => 55, 'COMPLETE_EXTERIOR' => 115,
            'COMPLETE_INTERIOR' => 150, 'COMPLETE_VEHICLE' => 250, 'ENGINE_BAY' => 40,
            'HEADLIGHTS' => 60, 'ODOR_OZONE' => 55, 'PET_HAIR_SMALL' => 30,
            'PET_HAIR_MEDIUM' => 35, 'PET_HAIR_LARGE' => 40
        };
        List<PricebookEntry> entries = new List<PricebookEntry>();
        for (Product2 p : products) {
            entries.add(new PricebookEntry(
                Pricebook2Id = Test.getStandardPricebookId(),
                Product2Id = p.Id,
                UnitPrice = prices.get(p.ProductCode),
                IsActive = true
            ));
        }
        insert entries;

        insert new List<Service_Zone__c>{
            new Service_Zone__c(Name = '30040', Zone__c = 1, Travel_Fee__c = 0),
            new Service_Zone__c(Name = '30024', Zone__c = 2, Travel_Fee__c = 15)
        };

        insert new Booking_Request__c(
            Customer_Name__c = 'Existing Client',
            ZIP_Code__c = '30040',
            Requested_Start__c = existingStart(),
            Requested_End__c = existingStart().addHours(3),
            Quoted_Total__c = 150,
            Status__c = RequestDetailBooking.STATUS_PENDING
        );
    }

    // ---------- Quotes: prices come from the price book, math is in code ----------

    @IsTest
    static void mediumInteriorHeavyWithOdorInZone2() {
        // 150 x 1.10 = 165; heavy 150 x 1.10 x 0.25 = 41.25 -> 41; odor 55; travel 15
        GetDetailQuote.QuoteOutput result = quoteFor('COMPLETE_INTERIOR', 'medium', '30024', 'ODOR_OZONE', 'heavy', false, true);
        Assert.isTrue(result.canQuote);
        Assert.areEqual(276, result.total.intValue());
        Assert.areEqual(25, result.deposit.intValue(), 'New clients pay the deposit');
        // 180 x 1.10 = 198, plus 180 x 1.10 x 0.25 = 49.5, total 247.5 -> 248
        Assert.areEqual(248, result.durationMinutes);
        Assert.isTrue(result.breakdown.contains('Travel, zone 2: $15'), result.breakdown);
    }

    @IsTest
    static void luxuryCareAddsTenPercentAndRegularsPayNoDeposit() {
        // 250 + 10% = 275
        GetDetailQuote.QuoteOutput result = quoteFor('COMPLETE_VEHICLE', 'small', '30040', null, 'normal', true, false);
        Assert.areEqual(275, result.total.intValue());
        Assert.areEqual(0, result.deposit.intValue());
    }

    @IsTest
    static void roundsHalfUpAndPricesPetHairBySize() {
        // Casual wording is normalized. 250 x 1.25 = 312.5 -> 313; large pet hair 40
        GetDetailQuote.QuoteOutput result = quoteFor('complete vehicle', 'Large', '30040', 'pet hair', null, null, null);
        Assert.areEqual(353, result.total.intValue());
        Assert.areEqual(25, result.deposit.intValue(), 'Unknown client status counts as new');
    }

    @IsTest
    static void heavyConditionDoesNotChargeExteriorOnlyPackages() {
        GetDetailQuote.QuoteOutput result = quoteFor('EXPRESS_EXTERIOR', 'small', '30040', null, 'heavy', false, false);
        Assert.areEqual(55, result.total.intValue());
    }

    @IsTest
    static void outsideServiceAreaHasNoInstantPrice() {
        GetDetailQuote.QuoteOutput result = quoteFor('COMPLETE_INTERIOR', 'small', '30301', null, 'normal', false, true);
        Assert.isFalse(result.canQuote);
        Assert.isTrue(result.ownerCanReview);
        Assert.isNull(result.total);
        Assert.isTrue(result.reason.contains('outside'), result.reason);
    }

    @IsTest
    static void extremeConditionNeedsPhotoQuote() {
        GetDetailQuote.QuoteOutput result = quoteFor('COMPLETE_INTERIOR', 'small', '30040', null, 'extreme', false, true);
        Assert.isFalse(result.canQuote);
        Assert.isTrue(result.ownerCanReview);
        Assert.isTrue(result.reason.contains('photo quote'), result.reason);
    }

    @IsTest
    static void biohazardMoldAndFloodAreDeclined() {
        for (String condition : new List<String>{ 'biohazard', 'mold', 'flood' }) {
            GetDetailQuote.QuoteOutput result = quoteFor('COMPLETE_INTERIOR', 'small', '30040', null, condition, false, true);
            Assert.isFalse(result.canQuote, condition);
            Assert.isFalse(result.ownerCanReview, condition);
        }
    }

    @IsTest
    static void unknownServicesGetNoMadeUpPrice() {
        GetDetailQuote.QuoteOutput pkg = quoteFor('CERAMIC_COATING', 'small', '30040', null, 'normal', false, true);
        Assert.isFalse(pkg.canQuote);
        Assert.isTrue(pkg.reason.contains('COMPLETE_INTERIOR'), 'Lists the real packages: ' + pkg.reason);

        GetDetailQuote.QuoteOutput addOn = quoteFor('COMPLETE_INTERIOR', 'small', '30040', 'WAX', 'normal', false, true);
        Assert.isFalse(addOn.canQuote);
        Assert.isTrue(addOn.reason.contains('PET_HAIR'), 'Lists the real add-ons: ' + addOn.reason);
    }

    @IsTest
    static void unknownVehicleSizeIsRejected() {
        GetDetailQuote.QuoteOutput result = quoteFor('COMPLETE_INTERIOR', 'huge', '30040', null, 'normal', false, true);
        Assert.isFalse(result.canQuote);
    }

    @IsTest
    static void quoteTellsTheAgentTodaysDate() {
        String today = Datetime.now().format('EEEE, MMMM d, yyyy', RequestDetailBooking.BUSINESS_TIME_ZONE);
        Assert.areEqual(today, quoteFor('COMPLETE_INTERIOR', 'small', '30040', null, 'normal', false, true).today);
        Assert.areEqual(today, quoteFor('COMPLETE_INTERIOR', 'small', '30301', null, 'normal', false, true).today, 'Also when there is no price');
    }

    // ---------- Bookings: code decides what gets saved ----------

    @IsTest
    static void bookingIsAlwaysPendingOwnerApprovalWithPriceFromPriceBook() {
        RequestDetailBooking.BookingOutput result = book(at(20, 10), true, '30040', 'normal');
        Assert.isTrue(result.submitted, result.message);
        Assert.areEqual(RequestDetailBooking.STATUS_PENDING, result.status);

        Booking_Request__c saved = savedBooking(result);
        Assert.areEqual(RequestDetailBooking.STATUS_PENDING, saved.Status__c);
        Assert.areEqual(150, saved.Quoted_Total__c.intValue());
        Assert.areEqual(25, saved.Deposit__c.intValue());
        Assert.areEqual(RequestDetailBooking.parseStart(at(20, 10)).addMinutes(180), saved.Requested_End__c);
    }

    @IsTest
    static void noWaterOrOutletMeansNoBooking() {
        Integer before = [SELECT COUNT() FROM Booking_Request__c];
        RequestDetailBooking.BookingOutput result = book(at(20, 10), false, '30040', 'normal');
        Assert.isFalse(result.submitted);
        Assert.areEqual(before, [SELECT COUNT() FROM Booking_Request__c]);
    }

    @IsTest
    static void overlappingJobsAreBlockedIncludingTheBuffer() {
        // The existing job runs 10:00-13:00, plus a 60-minute buffer.
        RequestDetailBooking.BookingOutput tooSoon = book(at(10, 13, 30), true, '30040', 'normal');
        Assert.isFalse(tooSoon.submitted);
        Assert.isTrue(tooSoon.message.contains('overlaps'), tooSoon.message);

        RequestDetailBooking.BookingOutput afterBuffer = book(at(10, 14), true, '30040', 'normal');
        Assert.isTrue(afterBuffer.submitted, afterBuffer.message);
    }

    @IsTest
    static void pastOrUnreadableTimesAreRejected() {
        String yesterday = Datetime.now().addDays(-1).format('yyyy-MM-dd HH:mm', RequestDetailBooking.BUSINESS_TIME_ZONE);
        Assert.isFalse(book(yesterday, true, '30040', 'normal').submitted);
        Assert.isFalse(book('next Saturday morning', true, '30040', 'normal').submitted);
    }

    @IsTest
    static void weekdayMustMatchTheDate() {
        String start = at(20, 10);
        String wrongDay = RequestDetailBooking.parseStart(start).addDays(1).format('EEEE', RequestDetailBooking.BUSINESS_TIME_ZONE);
        String rightDay = RequestDetailBooking.parseStart(start).format('EEEE', RequestDetailBooking.BUSINESS_TIME_ZONE);
        for (String bad : new List<String>{ wrongDay, null }) {
            RequestDetailBooking.BookingOutput refused = bookOn(bad, start, true, '30040', 'normal');
            Assert.isFalse(refused.submitted, 'Booked a ' + bad);
            Assert.isTrue(refused.message.contains(rightDay), 'Names the real weekday: ' + refused.message);
        }
        RequestDetailBooking.BookingOutput saved = bookOn(rightDay.toLowerCase(), start, true, '30040', 'normal');
        Assert.isTrue(saved.submitted, saved.message);
        Assert.isTrue(saved.message.contains(rightDay), saved.message);
    }

    @IsTest
    static void outsideAreaGoesToOwnerReviewWithoutAPrice() {
        RequestDetailBooking.BookingOutput result = book(at(20, 10), true, '30301', 'normal');
        Assert.isTrue(result.submitted, result.message);
        Assert.areEqual(RequestDetailBooking.STATUS_OWNER_REVIEW, result.status);
        Booking_Request__c saved = savedBooking(result);
        Assert.isNull(saved.Quoted_Total__c);
        Assert.isTrue(saved.Owner_Review_Reason__c.contains('outside'));
    }

    @IsTest
    static void declinedConditionSavesNothing() {
        Integer before = [SELECT COUNT() FROM Booking_Request__c];
        RequestDetailBooking.BookingOutput result = book(at(20, 10), true, '30040', 'biohazard');
        Assert.isFalse(result.submitted);
        Assert.areEqual(before, [SELECT COUNT() FROM Booking_Request__c]);
    }

    // ---------- As the agent user: least access, not the admin who runs the tests ----------

    @IsTest
    static void agentUserCanQuoteAndBook() {
        System.runAs(agentLikeUser()) {
            GetDetailQuote.QuoteOutput quote = quoteFor('COMPLETE_INTERIOR', 'small', '30040', null, 'normal', false, true);
            Assert.isTrue(quote.canQuote, quote.reason);
            RequestDetailBooking.BookingOutput result = book(at(20, 10), true, '30040', 'normal');
            Assert.isTrue(result.submitted, result.message);
            Assert.areEqual(RequestDetailBooking.STATUS_PENDING, result.status);
        }
    }

    @IsTest
    static void agentUserIsBlockedByBookingsItCannotSee() {
        System.runAs(agentLikeUser()) {
            Assert.areEqual(0, [SELECT COUNT() FROM Booking_Request__c], 'The agent user must not see other bookings');
            RequestDetailBooking.BookingOutput result = book(at(10, 11), true, '30040', 'normal');
            Assert.isFalse(result.submitted, 'Double-booked over a job the agent user cannot see');
            Assert.isTrue(result.message.contains('overlaps'), result.message);
        }
    }

    @IsTest
    static void onlyTheOwnerCanConfirm() {
        System.runAs(agentLikeUser()) {
            try {
                insert new Booking_Request__c(Customer_Name__c = 'Sneaky', Status__c = 'Confirmed');
                Assert.fail('Expected the validation rule to block Confirmed');
            } catch (DmlException e) {
                Assert.isTrue(e.getMessage().contains('Only the owner can confirm'), e.getMessage());
            }
        }
    }

    // ---------- Helpers ----------

    /** A user with no access except the agent's own permission set. */
    private static User agentLikeUser() {
        User agent = new User(
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1].Id,
            LastName = 'AgentLike', Alias = 'agntlike', Email = 'agentlike@example.com',
            Username = 'agentlike' + Datetime.now().getTime() + '@example.com',
            TimeZoneSidKey = 'America/New_York', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        insert agent;
        insert new PermissionSetAssignment(
            AssigneeId = agent.Id,
            PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'PrimeShine_Agent_Access' LIMIT 1].Id
        );
        return agent;
    }

    /** The booking book() saved. Found by customer, because auto-numbers can repeat inside a test. */
    private static Booking_Request__c savedBooking(RequestDetailBooking.BookingOutput result) {
        Booking_Request__c saved = [
            SELECT Name, Status__c, Quoted_Total__c, Deposit__c, Requested_End__c, Owner_Review_Reason__c
            FROM Booking_Request__c WHERE Customer_Name__c = 'Test Customer'
        ];
        Assert.areEqual(saved.Name, result.bookingNumber);
        return saved;
    }

    private static Product2 product(String name, String code, String family,
            Integer minutes, Decimal interiorPortion, Integer interiorMinutes) {
        return new Product2(
            Name = name, ProductCode = code, Family = family, IsActive = true,
            Duration_Minutes__c = minutes,
            Interior_Portion__c = interiorPortion,
            Interior_Minutes__c = interiorMinutes
        );
    }

    /** The existing job: 10 days from today, 10:00 Eastern. */
    private static Datetime existingStart() {
        return RequestDetailBooking.parseStart(at(10, 10));
    }

    /** A start time N days from today, as the agent would send it (Eastern Time text). */
    private static String at(Integer daysAhead, Integer hour) {
        return at(daysAhead, hour, 0);
    }

    private static String at(Integer daysAhead, Integer hour, Integer minute) {
        return String.valueOf(Date.today().addDays(daysAhead)) + ' '
            + String.valueOf(hour).leftPad(2, '0') + ':' + String.valueOf(minute).leftPad(2, '0');
    }

    private static GetDetailQuote.QuoteOutput quoteFor(String packageCode, String size, String zipCode,
            String addOns, String condition, Boolean luxuryCare, Boolean newClient) {
        GetDetailQuote.QuoteInput input = new GetDetailQuote.QuoteInput();
        input.packageCode = packageCode;
        input.vehicleSize = size;
        input.zipCode = zipCode;
        input.addOnCodes = addOns;
        input.condition = condition;
        input.luxuryCare = luxuryCare;
        input.newClient = newClient;
        return GetDetailQuote.getQuote(new List<GetDetailQuote.QuoteInput>{ input })[0];
    }

    private static RequestDetailBooking.BookingOutput book(String startText, Boolean waterAndOutlet,
            String zipCode, String condition) {
        Datetime startAt = RequestDetailBooking.parseStart(startText);
        String weekday = startAt == null ? 'Saturday' : startAt.format('EEEE', RequestDetailBooking.BUSINESS_TIME_ZONE);
        return bookOn(weekday, startText, waterAndOutlet, zipCode, condition);
    }

    private static RequestDetailBooking.BookingOutput bookOn(String weekday, String startText, Boolean waterAndOutlet,
            String zipCode, String condition) {
        RequestDetailBooking.BookingInput input = new RequestDetailBooking.BookingInput();
        input.customerName = 'Test Customer';
        input.requestedStart = startText;
        input.requestedWeekday = weekday;
        input.hasWaterAndOutlet = waterAndOutlet;
        input.packageCode = 'COMPLETE_INTERIOR';
        input.vehicleSize = 'small';
        input.zipCode = zipCode;
        input.condition = condition;
        input.newClient = true;
        return RequestDetailBooking.requestBooking(new List<RequestDetailBooking.BookingInput>{ input })[0];
    }
}
