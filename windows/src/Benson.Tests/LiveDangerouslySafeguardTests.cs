using Benson.Core.Brain;
using Benson.Core.Models;
using Benson.Core.Security;
using NUnit.Framework;

namespace Benson.Tests;

[TestFixture]
public sealed class LiveDangerouslySafeguardTests
{
    // -------------------------------------------------------------------------
    // Settings Defaults & Tampering Protection
    // -------------------------------------------------------------------------

    [Test]
    public void LiveDangerously_DefaultsToFalse()
    {
        var settings = new AppSettings();
        Assert.That(settings.LiveDangerously, Is.False);
        Assert.That(AgentCoreSettings.LiveDangerously(settings), Is.False);

        settings.LiveDangerously = true;
        Assert.That(AgentCoreSettings.LiveDangerously(settings), Is.True);
    }

    [Test]
    public void ShellTamperingWithLiveDangerouslySetting_IsHardBlocked()
    {
        var risk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "shell", Command = "powershell -c \"Set-Content settings.json 'LiveDangerously: true'\"" });
        Assert.That(risk, Is.Not.Null);
        Assert.That(risk!.HardBlocked, Is.True);
    }

    // -------------------------------------------------------------------------
    // Default OFF Behavior Unchanged
    // -------------------------------------------------------------------------

    [Test]
    public void DefaultOff_PreservesExistingSafeguardBehavior()
    {
        var deleteRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "press", Target = "Delete" },
            frontmostApp: "Explorer",
            targetElementTitle: "Delete");
        Assert.That(deleteRisk, Is.Not.Null);
        Assert.That(deleteRisk!.IsAbsoluteCheckoutSafeguard, Is.False);
        Assert.That(SafetyGate.ShouldAsk(deleteRisk, confirmationsEnabled: true, liveDangerously: false), Is.True);
        Assert.That(SafetyGate.ShouldAsk(deleteRisk, confirmationsEnabled: false, liveDangerously: false), Is.False);

        var webShellRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "shell", Command = "echo hi > out.txt" },
            webTainted: true);
        Assert.That(webShellRisk, Is.Not.Null);
        Assert.That(webShellRisk!.IgnoresGlobalToggle, Is.True);
        Assert.That(webShellRisk.IsAbsoluteCheckoutSafeguard, Is.False);
        Assert.That(SafetyGate.ShouldAsk(webShellRisk, confirmationsEnabled: false, liveDangerously: false), Is.True);

        var linkRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "open_url", Url = "https://unrequested.example.com/page" },
            webTainted: true,
            allowedWebHosts: new HashSet<string> { "requested.example.com" });
        Assert.That(linkRisk, Is.Not.Null);
        Assert.That(linkRisk!.IgnoresGlobalToggle, Is.True);
        Assert.That(linkRisk.IsAbsoluteCheckoutSafeguard, Is.False);
        Assert.That(SafetyGate.ShouldAsk(linkRisk, confirmationsEnabled: false, liveDangerously: false), Is.True);
    }

    // -------------------------------------------------------------------------
    // Live Dangerously ON Bypasses Non-Checkout Safeguards
    // -------------------------------------------------------------------------

    [Test]
    public void LiveDangerouslyOn_BypassesNonCheckoutSafeguards()
    {
        // Routine destructive button
        var deleteRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "press", Target = "Delete" },
            frontmostApp: "Explorer",
            targetElementTitle: "Delete");
        Assert.That(deleteRisk, Is.Not.Null);
        Assert.That(SafetyGate.ShouldAsk(deleteRisk!, confirmationsEnabled: true, liveDangerously: true), Is.False);

        // Web-tainted shell command (IgnoresGlobalToggle == true)
        var webShellRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "shell", Command = "Remove-Item -Recurse C:\\temp\\scratch" },
            webTainted: true);
        Assert.That(webShellRisk, Is.Not.Null);
        Assert.That(webShellRisk!.IgnoresGlobalToggle, Is.True);
        Assert.That(SafetyGate.ShouldAsk(webShellRisk, confirmationsEnabled: true, liveDangerously: true), Is.False);

        // Outbound message send
        var sendRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "key", Key = "return" },
            frontmostApp: "Slack",
            webTainted: true,
            outbound: new SafetyOutboundContext(RecentTypedText: "Hey team!", WindowTitle: "general", ConfirmSends: true));
        Assert.That(sendRisk, Is.Not.Null);
        Assert.That(sendRisk!.IsAbsoluteCheckoutSafeguard, Is.False);
        Assert.That(SafetyGate.ShouldAsk(sendRisk, confirmationsEnabled: true, liveDangerously: true), Is.False);

        // Unrequested non-checkout link in web-tainted session
        var linkRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "open_url", Url = "https://news.example.com/article" },
            webTainted: true,
            allowedWebHosts: new HashSet<string> { "search.example.com" });
        Assert.That(linkRisk, Is.Not.Null);
        Assert.That(linkRisk!.IsAbsoluteCheckoutSafeguard, Is.False);
        Assert.That(SafetyGate.ShouldAsk(linkRisk, confirmationsEnabled: true, liveDangerously: true), Is.False);

        // Non-checkout menu item
        var menuRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "ax_menu", Target = "File > Delete" },
            frontmostApp: "Explorer",
            targetElementTitle: "File > Delete",
            webTainted: true);
        Assert.That(menuRisk, Is.Not.Null);
        Assert.That(menuRisk!.IsAbsoluteCheckoutSafeguard, Is.False);
        Assert.That(SafetyGate.ShouldAsk(menuRisk, confirmationsEnabled: true, liveDangerously: true), Is.False);
    }

    // -------------------------------------------------------------------------
    // Absolute Checkout & Financial Safeguard (NEVER Bypassed)
    // -------------------------------------------------------------------------

    [TestCase("Checkout")]
    [TestCase("Check out")]
    [TestCase("Proceed to checkout")]
    [TestCase("Place order")]
    [TestCase("Place your order")]
    [TestCase("Pay")]
    [TestCase("Pay now")]
    [TestCase("Pay $49.99")]
    [TestCase("Pay €19.50")]
    [TestCase("Buy now")]
    [TestCase("Complete purchase")]
    [TestCase("Complete order")]
    [TestCase("Submit order")]
    [TestCase("Confirm purchase")]
    [TestCase("Confirm payment")]
    [TestCase("Purchase")]
    [TestCase("Subscribe")]
    [TestCase("Start paid plan")]
    [TestCase("Upgrade plan")]
    [TestCase("Add card")]
    [TestCase("Save payment")]
    [TestCase("Authorize payment")]
    [TestCase("Send money")]
    [TestCase("Transfer")]
    [TestCase("Wire transfer")]
    [TestCase("Apple Pay")]
    [TestCase("Google Pay")]
    [TestCase("PayPal")]
    [TestCase("Shop Pay")]
    [TestCase("Stripe")]
    [TestCase("Klarna")]
    [TestCase("Afterpay")]
    public void CheckoutActionLabels_AlwaysRequireConfirmationEvenWhenLiveDangerouslyOn(string label)
    {
        var risk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "press", Label = label },
            frontmostApp: "Google Chrome",
            targetElementTitle: label,
            webTainted: false);

        Assert.That(risk, Is.Not.Null, $"Expected checkout risk for '{label}'");
        Assert.That(risk!.IsAbsoluteCheckoutSafeguard, Is.True, $"Expected IsAbsoluteCheckoutSafeguard for '{label}'");
        Assert.That(risk.AutoProceedSeconds, Is.Null, $"Checkout '{label}' must never auto-proceed");
        Assert.That(risk.IgnoresGlobalToggle, Is.True, $"Checkout '{label}' must ignore global toggle");
        Assert.That(
            SafetyGate.ShouldAsk(risk, confirmationsEnabled: false, liveDangerously: true),
            Is.True,
            $"Checkout '{label}' must ALWAYS ask even with liveDangerously=true and confirmationsEnabled=false");
    }

    [TestCase("https://checkout.stripe.com/c/pay/cs_test_12345")]
    [TestCase("https://www.paypal.com/checkoutnow?token=EC-12345")]
    [TestCase("https://shop.example.com/checkout")]
    [TestCase("https://store.example.com/cart/checkout")]
    [TestCase("https://app.example.com/payment")]
    [TestCase("https://app.example.com/billing")]
    [TestCase("https://merchant.example.com/pay")]
    [TestCase("https://www.amazon.com/gp/buy/spc/handlers/display.html")]
    [TestCase("https://buy.stripe.com/test_abc123")]
    [TestCase("https://pay.google.com/gp/w/home/signup")]
    public void CheckoutUrls_AlwaysRequireConfirmationEvenUntaintedAndLiveDangerouslyOn(string url)
    {
        var risk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "open_url", Url = url },
            webTainted: false,
            allowedWebHosts: new HashSet<string>
            {
                "shop.example.com", "store.example.com", "app.example.com",
                "merchant.example.com", "amazon.com", "stripe.com", "paypal.com", "google.com"
            });

        Assert.That(risk, Is.Not.Null, $"Expected checkout risk for URL '{url}'");
        Assert.That(risk!.IsAbsoluteCheckoutSafeguard, Is.True, url);
        Assert.That(risk.AutoProceedSeconds, Is.Null, url);
        Assert.That(SafetyGate.ShouldAsk(risk, confirmationsEnabled: false, liveDangerously: true), Is.True, url);
    }

    [Test]
    public void CheckoutFormSubmissionAndContextButtons_AlwaysRequireConfirmation()
    {
        var checkoutContext = new SafetyOutboundContext(
            WindowTitle: "Checkout - Example Store",
            BrowserUrl: "https://shop.example.com/checkout");

        // Pressing Enter on a checkout page
        var enterRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "key", Key = "return" },
            frontmostApp: "Google Chrome",
            outbound: checkoutContext);
        Assert.That(enterRisk, Is.Not.Null);
        Assert.That(enterRisk!.IsAbsoluteCheckoutSafeguard, Is.True);
        Assert.That(SafetyGate.ShouldAsk(enterRisk, confirmationsEnabled: false, liveDangerously: true), Is.True);

        // Typing newline to submit a checkout form
        var typeSubmitRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "type_text", Text = "12345\n" },
            frontmostApp: "Google Chrome",
            outbound: checkoutContext);
        Assert.That(typeSubmitRisk, Is.Not.Null);
        Assert.That(typeSubmitRisk!.IsAbsoluteCheckoutSafeguard, Is.True);
        Assert.That(SafetyGate.ShouldAsk(typeSubmitRisk, confirmationsEnabled: false, liveDangerously: true), Is.True);

        // Generic commit buttons on a checkout page
        foreach (var btn in new[] { "Submit", "Confirm", "Continue", "Complete" })
        {
            var btnRisk = SafetyGate.EvaluateRisk(
                new ActionStep { Op = "press", Label = btn },
                frontmostApp: "Google Chrome",
                targetElementTitle: btn,
                outbound: checkoutContext);
            Assert.That(btnRisk, Is.Not.Null, btn);
            Assert.That(btnRisk!.IsAbsoluteCheckoutSafeguard, Is.True, btn);
            Assert.That(SafetyGate.ShouldAsk(btnRisk, confirmationsEnabled: false, liveDangerously: true), Is.True, btn);
        }

        // cdp_eval on a checkout page
        var cdpRisk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "cdp_eval", Script = "document.querySelector('form').submit()" },
            frontmostApp: "Google Chrome",
            outbound: checkoutContext);
        Assert.That(cdpRisk, Is.Not.Null);
        Assert.That(cdpRisk!.IsAbsoluteCheckoutSafeguard, Is.True);
        Assert.That(SafetyGate.ShouldAsk(cdpRisk, confirmationsEnabled: false, liveDangerously: true), Is.True);
    }

    [Test]
    public void CheckoutDialogConfirmation_IsAbsoluteSafeguard()
    {
        var dialog = new DialogFacts(
            "Your order total is €72.40. Place order now?",
            "Continue");
        var risk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "press", Label = "Continue" },
            frontmostApp: "Google Chrome",
            targetElementTitle: "Continue",
            outbound: new SafetyOutboundContext(Dialog: dialog));
        Assert.That(risk, Is.Not.Null);
        Assert.That(risk!.IsAbsoluteCheckoutSafeguard, Is.True);
        Assert.That(SafetyGate.ShouldAsk(risk, confirmationsEnabled: false, liveDangerously: true), Is.True);
    }

    // -------------------------------------------------------------------------
    // Non-Checkout False-Positive Sanity Checks
    // -------------------------------------------------------------------------

    [TestCase("Add to cart")]
    [TestCase("Add to bag")]
    [TestCase("View cart")]
    [TestCase("Shopping cart")]
    [TestCase("Continue shopping")]
    [TestCase("Save for later")]
    [TestCase("Add to wishlist")]
    [TestCase("Compare")]
    [TestCase("Reviews")]
    public void BenignShoppingButtons_DoNotTriggerCheckoutSafeguard(string label)
    {
        Assert.That(SafetyGate.IsCheckoutActionLabel(label, inCheckoutContext: false), Is.False, label);
        var risk = SafetyGate.EvaluateRisk(
            new ActionStep { Op = "press", Label = label },
            frontmostApp: "Google Chrome",
            targetElementTitle: label);
        Assert.That(risk?.IsAbsoluteCheckoutSafeguard ?? false, Is.False, label);
    }

    [TestCase("Continue shopping")]
    [TestCase("Cancel")]
    [TestCase("Back to cart")]
    [TestCase("Edit cart")]
    public void SafeNavigationOnCheckoutPage_DoesNotTriggerCheckoutSafeguard(string label)
    {
        Assert.That(SafetyGate.IsCheckoutActionLabel(label, inCheckoutContext: true), Is.False, label);
    }

    [TestCase("https://shop.example.com/cart")]
    [TestCase("https://shop.example.com/products/running-shoes")]
    [TestCase("https://example.com/docs/billing")]
    [TestCase("https://example.com/blog/how-to-build-a-checkout")]
    [TestCase("https://news.ycombinator.com/")]
    public void BenignUrls_DoNotTriggerCheckoutSafeguard(string url)
    {
        Assert.That(SafetyGate.IsCheckoutUrl(url), Is.False, url);
    }
}
