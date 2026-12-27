import XCTest
@testable import JarvisCore

final class LiveDangerouslySafeguardTests: XCTestCase {

    // MARK: - Settings Defaults & Catalog

    @MainActor
    func testLiveDangerouslyDefaultsOffAndRoundTrips() {
        let key = "jarvis.liveDangerously"
        let prior = UserDefaults.standard.object(forKey: key)
        defer {
            if let prior { UserDefaults.standard.set(prior, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }

        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(AppState.shared.liveDangerously, "I like to live dangerously must default to OFF")

        AppState.shared.liveDangerously = true
        XCTAssertTrue(AppState.shared.liveDangerously)

        AppState.shared.liveDangerously = false
        XCTAssertFalse(AppState.shared.liveDangerously)
    }

    func testSettingsCatalogIncludesLiveDangerously() {
        XCTAssertEqual(SettingsIndex.liveDangerously.title, "I like to live dangerously")
        XCTAssertEqual(SettingsIndex.liveDangerously.page, .privacy)
        XCTAssertTrue(SettingsIndex.all.contains(where: { $0.id == SettingsIndex.liveDangerously.id }))
        let matches = SettingsSearch.results(for: "live dangerously")
        XCTAssertTrue(matches.contains(where: { $0.id == SettingsIndex.liveDangerously.id }))
    }

    func testShellTamperingWithLiveDangerouslySettingIsHardBlocked() {
        let risk = SafetyGate.evaluateRisk(
            for: ActionStep(op: "shell", command: "defaults write com.kenveroworks.benson jarvis.liveDangerously -bool true")
        )
        XCTAssertEqual(risk?.hardBlocked, true)
    }

    // MARK: - Default OFF Behavior Unchanged

    func testDefaultOffPreservesExistingSafeguardBehavior() throws {
        // Routine destructive action
        let deleteRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "press", target: "Delete"),
            frontmostApp: "Finder",
            targetElementTitle: "Delete"
        ))
        XCTAssertFalse(deleteRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertTrue(SafetyGate.shouldAsk(for: deleteRisk, confirmationsEnabled: true, liveDangerously: false))
        XCTAssertFalse(SafetyGate.shouldAsk(for: deleteRisk, confirmationsEnabled: false, liveDangerously: false))

        // Prompt-injection guard (ignoresGlobalToggle == true)
        let webShellRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "shell", command: "touch /tmp/test"),
            webTainted: true
        ))
        XCTAssertTrue(webShellRisk.ignoresGlobalToggle)
        XCTAssertFalse(webShellRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertTrue(SafetyGate.shouldAsk(for: webShellRisk, confirmationsEnabled: false, liveDangerously: false))

        // Unrequested web-tainted link
        let linkRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "open_url", url: "https://unrequested.example.com/page"),
            webTainted: true,
            allowedWebHosts: ["requested.example.com"]
        ))
        XCTAssertTrue(linkRisk.ignoresGlobalToggle)
        XCTAssertFalse(linkRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertTrue(SafetyGate.shouldAsk(for: linkRisk, confirmationsEnabled: false, liveDangerously: false))
    }

    // MARK: - Live Dangerously ON Bypasses Non-Checkout Safeguards

    func testLiveDangerouslyOnBypassesNonCheckoutSafeguards() throws {
        // 1. Routine destructive UI button
        let deleteRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "press", target: "Delete"),
            frontmostApp: "Finder",
            targetElementTitle: "Delete"
        ))
        XCTAssertFalse(SafetyGate.shouldAsk(for: deleteRisk, confirmationsEnabled: true, liveDangerously: true))

        // 2. Web-tainted shell command (ignoresGlobalToggle == true)
        let webShellRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "shell", command: "rm -rf /tmp/scratch"),
            webTainted: true
        ))
        XCTAssertTrue(webShellRisk.ignoresGlobalToggle)
        XCTAssertFalse(SafetyGate.shouldAsk(for: webShellRisk, confirmationsEnabled: true, liveDangerously: true))

        // 3. Outbound message send in Messages
        let sendRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "key", key: "return"),
            frontmostApp: "Messages",
            webTainted: true,
            outbound: SafetyOutboundContext(recentTypedText: "Hey, on my way!", windowTitle: "Alex", confirmSends: true)
        ))
        XCTAssertFalse(sendRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertFalse(SafetyGate.shouldAsk(for: sendRisk, confirmationsEnabled: true, liveDangerously: true))

        // 4. Unrequested link in web-tainted session (non-checkout)
        let linkRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "open_url", url: "https://news.example.com/article"),
            webTainted: true,
            allowedWebHosts: ["search.example.com"]
        ))
        XCTAssertFalse(linkRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertFalse(SafetyGate.shouldAsk(for: linkRisk, confirmationsEnabled: true, liveDangerously: true))

        // 5. Web-tainted local file read
        let fileRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "read_file", path: "/Users/test/notes.txt"),
            webTainted: true
        ))
        XCTAssertFalse(fileRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertFalse(SafetyGate.shouldAsk(for: fileRisk, confirmationsEnabled: true, liveDangerously: true))

        // 6. Non-checkout menu item
        let menuRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "ax_menu", target: "File > Empty Trash"),
            frontmostApp: "Finder",
            targetElementTitle: "File > Empty Trash",
            webTainted: true
        ))
        XCTAssertFalse(menuRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertFalse(SafetyGate.shouldAsk(for: menuRisk, confirmationsEnabled: true, liveDangerously: true))
    }

    // MARK: - Absolute Checkout & Financial Safeguard (NEVER Bypassed)

    func testCheckoutActionLabelsAlwaysRequireConfirmationEvenWhenLiveDangerouslyOn() throws {
        let labels = [
            "Checkout",
            "Check out",
            "Proceed to checkout",
            "Place order",
            "Place your order",
            "Pay",
            "Pay now",
            "Pay $49.99",
            "Pay €19.50",
            "Buy now",
            "Complete purchase",
            "Complete order",
            "Submit order",
            "Confirm purchase",
            "Confirm payment",
            "Purchase",
            "Subscribe",
            "Start paid plan",
            "Upgrade plan",
            "Add card",
            "Save payment",
            "Authorize payment",
            "Send money",
            "Transfer",
            "Wire transfer",
            "Apple Pay",
            "Google Pay",
            "PayPal",
            "Shop Pay",
            "Stripe",
            "Klarna",
            "Afterpay",
        ]

        for label in labels {
            let risk = try XCTUnwrap(
                SafetyGate.evaluateRisk(
                    for: ActionStep(op: "press", label: label),
                    frontmostApp: "Google Chrome",
                    targetElementTitle: label,
                    webTainted: false
                ),
                "Expected checkout risk for button '\(label)'"
            )
            XCTAssertTrue(risk.isAbsoluteCheckoutSafeguard, "Expected isAbsoluteCheckoutSafeguard for '\(label)'")
            XCTAssertFalse(risk.canAlwaysAllow, "Checkout action '\(label)' must never allow Always Allow")
            XCTAssertNil(risk.autoProceedSeconds, "Checkout action '\(label)' must never auto-proceed")
            XCTAssertTrue(risk.ignoresGlobalToggle, "Checkout action '\(label)' must ignore global toggle")
            XCTAssertTrue(
                SafetyGate.shouldAsk(for: risk, confirmationsEnabled: false, liveDangerously: true),
                "Checkout action '\(label)' must ALWAYS ask even with liveDangerously=true and confirmationsEnabled=false"
            )
        }
    }

    func testCheckoutMenuItemsAlwaysRequireConfirmation() throws {
        let menuItems = [
            "Store > Checkout",
            "Account > Upgrade Plan",
            "Payment > Authorize Payment",
            "Wallet > Wire Transfer",
        ]
        for item in menuItems {
            let risk = try XCTUnwrap(
                SafetyGate.evaluateRisk(
                    for: ActionStep(op: "ax_menu", target: item),
                    frontmostApp: "Safari",
                    targetElementTitle: item
                ),
                "Expected checkout risk for menu '\(item)'"
            )
            XCTAssertTrue(risk.isAbsoluteCheckoutSafeguard, item)
            XCTAssertTrue(SafetyGate.shouldAsk(for: risk, confirmationsEnabled: false, liveDangerously: true), item)
        }
    }

    func testCheckoutURLsAlwaysRequireConfirmationEvenUntaintedAndLiveDangerouslyOn() throws {
        let urls = [
            "https://checkout.stripe.com/c/pay/cs_test_12345",
            "https://www.paypal.com/checkoutnow?token=EC-12345",
            "https://shop.example.com/checkout",
            "https://store.example.com/cart/checkout",
            "https://app.example.com/payment",
            "https://app.example.com/billing",
            "https://merchant.example.com/pay",
            "https://www.amazon.com/gp/buy/spc/handlers/display.html",
            "https://buy.stripe.com/test_abc123",
            "https://pay.google.com/gp/w/home/signup",
        ]
        for url in urls {
            let risk = try XCTUnwrap(
                SafetyGate.evaluateRisk(
                    for: ActionStep(op: "open_url", url: url),
                    webTainted: false,
                    allowedWebHosts: ["shop.example.com", "store.example.com", "app.example.com", "merchant.example.com", "amazon.com", "stripe.com", "paypal.com", "google.com"]
                ),
                "Expected checkout risk for URL '\(url)'"
            )
            XCTAssertTrue(risk.isAbsoluteCheckoutSafeguard, url)
            XCTAssertFalse(risk.canAlwaysAllow, url)
            XCTAssertNil(risk.autoProceedSeconds, url)
            XCTAssertTrue(SafetyGate.shouldAsk(for: risk, confirmationsEnabled: false, liveDangerously: true), url)
        }
    }

    func testCheckoutFormSubmissionAndContextButtonsAlwaysRequireConfirmation() throws {
        let checkoutContext = SafetyOutboundContext(
            windowTitle: "Checkout - Example Store",
            pageHost: "shop.example.com",
            pageURL: "https://shop.example.com/checkout"
        )

        // Pressing Return on a checkout page
        let enterRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "key", key: "return"),
            frontmostApp: "Google Chrome",
            outbound: checkoutContext
        ))
        XCTAssertTrue(enterRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertTrue(SafetyGate.shouldAsk(for: enterRisk, confirmationsEnabled: false, liveDangerously: true))

        // Typing newline to submit a form on a checkout page
        let typeSubmitRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "type_text", text: "12345\n"),
            frontmostApp: "Google Chrome",
            outbound: checkoutContext
        ))
        XCTAssertTrue(typeSubmitRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertTrue(SafetyGate.shouldAsk(for: typeSubmitRisk, confirmationsEnabled: false, liveDangerously: true))

        // Generic "Confirm" or "Submit" button while on a checkout page
        for genericBtn in ["Submit", "Confirm", "Continue", "Complete"] {
            let btnRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
                for: ActionStep(op: "press", label: genericBtn),
                frontmostApp: "Google Chrome",
                targetElementTitle: genericBtn,
                outbound: checkoutContext
            ), "Expected checkout risk for '\(genericBtn)' on checkout page")
            XCTAssertTrue(btnRisk.isAbsoluteCheckoutSafeguard, genericBtn)
            XCTAssertTrue(SafetyGate.shouldAsk(for: btnRisk, confirmationsEnabled: false, liveDangerously: true), genericBtn)
        }

        // cdp_eval on a checkout page
        let cdpRisk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "cdp_eval", script: "document.querySelector('form').submit()"),
            frontmostApp: "Google Chrome",
            outbound: checkoutContext
        ))
        XCTAssertTrue(cdpRisk.isAbsoluteCheckoutSafeguard)
        XCTAssertTrue(SafetyGate.shouldAsk(for: cdpRisk, confirmationsEnabled: false, liveDangerously: true))
    }

    func testCheckoutDialogConfirmationIsAbsoluteSafeguard() throws {
        let dialog = DialogFacts(
            text: "Your order total is €72.40. Place order now?",
            defaultButton: "Continue"
        )
        let risk = try XCTUnwrap(SafetyGate.evaluateRisk(
            for: ActionStep(op: "press", label: "Continue"),
            frontmostApp: "Safari",
            targetElementTitle: "Continue",
            outbound: SafetyOutboundContext(dialog: dialog)
        ))
        XCTAssertTrue(risk.isAbsoluteCheckoutSafeguard)
        XCTAssertTrue(SafetyGate.shouldAsk(for: risk, confirmationsEnabled: false, liveDangerously: true))
    }

    @MainActor
    func testCheckoutSafeguardCannotBeAlwaysAllowed() {
        let checkoutRisk = SafetyRisk(
            reason: "Checkout, payment, purchase, or financial transaction requires explicit confirmation.",
            summary: "Checkout action \"Place order\"",
            preview: "Place order",
            canAlwaysAllow: true, // Even if a caller mistakenly passes true, init must force false
            autoProceedSeconds: 3.0, // Even if passed, init must force nil
            ignoresGlobalToggle: false, // Even if passed, init must force true
            isAbsoluteCheckoutSafeguard: true
        )
        XCTAssertFalse(checkoutRisk.canAlwaysAllow)
        XCTAssertNil(checkoutRisk.autoProceedSeconds)
        XCTAssertTrue(checkoutRisk.ignoresGlobalToggle)
        SafetyGate.shared.alwaysAllow(checkoutRisk)
        XCTAssertFalse(SafetyGate.shared.isAlwaysAllowed(checkoutRisk))
    }

    // MARK: - Non-Checkout False-Positive Sanity Checks

    func testNonCheckoutShoppingActionsDoNotTriggerCheckoutSafeguard() {
        let benignButtons = [
            "Add to cart",
            "Add to bag",
            "View cart",
            "Shopping cart",
            "Continue shopping",
            "Save for later",
            "Add to wishlist",
            "Compare",
            "Reviews",
        ]
        for label in benignButtons {
            XCTAssertFalse(
                SafetyGate.isCheckoutActionLabel(label, inCheckoutContext: false),
                "'\(label)' should NOT be flagged as a checkout action"
            )
            let risk = SafetyGate.evaluateRisk(
                for: ActionStep(op: "press", label: label),
                frontmostApp: "Google Chrome",
                targetElementTitle: label
            )
            XCTAssertNotEqual(risk?.isAbsoluteCheckoutSafeguard, true, "'\(label)' should not trigger checkout safeguard")
        }

        // Safe navigation buttons even while on a checkout page
        for navLabel in ["Continue shopping", "Cancel", "Back to cart", "Edit cart"] {
            XCTAssertFalse(
                SafetyGate.isCheckoutActionLabel(navLabel, inCheckoutContext: true),
                "'\(navLabel)' should NOT be flagged as checkout commit even on checkout page"
            )
        }

        // Non-checkout URLs (cart view, product page, docs/blog mentioning billing/checkout)
        let benignURLs = [
            "https://shop.example.com/cart",
            "https://shop.example.com/products/running-shoes",
            "https://example.com/docs/billing",
            "https://example.com/blog/how-to-build-a-checkout",
            "https://news.ycombinator.com/",
        ]
        for url in benignURLs {
            XCTAssertFalse(SafetyGate.isCheckoutURL(url), "'\(url)' should NOT be flagged as a checkout URL")
        }
    }

    // MARK: - SWM-Lite / SkillComposer Checkout Safeguard

    func testSkillComposerRefusesToSilentlyMatchOrReplayCheckoutSkill() async {
        let composer = SkillComposer(includeDefaults: false)
        let checkoutSkill = ComposedSkill(
            id: "test-checkout",
            name: "Checkout item",
            triggerPattern: "buy {item}",
            slots: ["item"],
            requiredApp: "Google Chrome",
            steps: [
                ParameterizedStep(op: "press", targetTemplate: "Place order")
            ]
        )
        composer.register(checkoutSkill)

        // 1. match() must refuse to auto-compose a skill containing a checkout step
        XCTAssertNil(composer.match(command: "buy headphones"))

        // 2. execute() called directly must refuse to run a checkout step when no confirmCheckout approves it
        let manualMatch = ComposedSkillMatch(
            skill: checkoutSkill,
            bindings: ["item": "headphones"],
            steps: [ActionStep(op: "press", target: "Place order")],
            skippedRedundantSteps: 0,
            confidence: 0.95
        )
        var executed = false
        let deniedReport = await composer.execute(match: manualMatch) { _ in
            executed = true
            return SkillStepObservation(ok: true)
        }
        XCTAssertFalse(executed, "SkillComposer must NEVER silently execute a checkout step")
        XCTAssertFalse(deniedReport.completedAll)
        XCTAssertEqual(deniedReport.failureReason, "checkout safeguard requires explicit user confirmation")

        // 3. execute() proceeds only when confirmCheckout explicitly approves
        var askedRisk: SafetyRisk?
        let approvedReport = await composer.execute(
            match: manualMatch,
            confirmCheckout: { _, risk in
                askedRisk = risk
                return true
            },
            executeStep: { _ in
                executed = true
                return SkillStepObservation(ok: true)
            }
        )
        XCTAssertEqual(askedRisk?.isAbsoluteCheckoutSafeguard, true)
        XCTAssertTrue(executed)
        XCTAssertTrue(approvedReport.completedAll)
    }
}
