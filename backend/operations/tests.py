from django.test import TestCase
from .models import Product, Balance, Sale, Movement


class OperationsTests(TestCase):
    def post(self, route, payload):
        return self.client.post("/api/" + route + "/", payload, content_type="application/json")

    def setUp(self):
        response = self.post("products", {"name": "Riz", "sku": "R01", "purchase_price": "2.50", "sale_price": "4.00"})
        self.assertEqual(response.status_code, 201)
        self.product = response.json()["id"]

    def receive(self, quantity=10):
        return self.post("stock", {"product": self.product, "delta": quantity, "location": "Principal", "reason": "Entrée"})

    def sell(self, reference, quantity):
        return self.post("sales", {"reference": reference, "location": "Principal",
                                   "lines": [{"product": self.product, "quantity": quantity}]})

    def test_sale_updates_stock_and_totals(self):
        self.assertEqual(self.receive().status_code, 201)
        response = self.sell("V1", 3)
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()["total"], "12.00")
        self.assertEqual(Balance.objects.get(product_id=self.product).quantity, 7)
        dashboard = self.client.get("/api/dashboard/").json()
        self.assertEqual(dashboard["revenue"], "12.00")
        self.assertEqual(dashboard["estimated_profit"], "4.50")

    def test_failed_sale_rolls_back_all_lines(self):
        self.receive(4)
        response = self.post("sales", {"reference": "V2", "lines": [
            {"product": self.product, "quantity": 2}, {"product": self.product, "quantity": 3}]})
        self.assertEqual(response.status_code, 400)
        self.assertEqual(Balance.objects.get(product_id=self.product).quantity, 4)
        self.assertEqual(Sale.objects.count(), 0)
        self.assertEqual(Movement.objects.count(), 1)

    def test_duplicate_reference_does_not_decrement_stock(self):
        self.receive()
        self.assertEqual(self.sell("V3", 2).status_code, 201)
        self.assertEqual(self.sell("V3", 2).status_code, 400)
        self.assertEqual(Balance.objects.get(product_id=self.product).quantity, 8)

    def test_negative_stock_rejected(self):
        self.receive(2)
        self.assertEqual(self.receive(-3).status_code, 400)
        self.assertEqual(Balance.objects.get(product_id=self.product).quantity, 2)

    def test_expenses_contacts_and_plans(self):
        self.assertEqual(self.post("expenses", {"label": "Transport", "amount": "5.25"}).status_code, 201)
        self.assertEqual(self.post("contacts", {"name": "Client A", "kind": "client"}).status_code, 201)
        self.assertEqual(self.post("plans", {"name": "Starter", "monthly_price": "10", "annual_price": "100", "location_limit": 1}).status_code, 201)
        self.assertEqual(len(self.client.get("/api/contacts/").json()), 1)
        self.assertEqual(len(self.client.get("/api/plans/").json()), 1)
        self.assertEqual(self.client.get("/api/dashboard/").json()["expenses"], "5.25")

    def test_invalid_amounts_and_duplicate_sku(self):
        for value in ["NaN", "-1", "1.001"]:
            self.assertEqual(self.post("expenses", {"label": "Test", "amount": value}).status_code, 400)
        self.assertEqual(self.post("products", {"name": "Autre", "sku": "R01", "purchase_price": 1, "sale_price": 2}).status_code, 400)

    def test_transfer_and_refund(self):
        self.receive(10)
        response = self.post("transfers", {"product": self.product, "quantity": 4, "location": "Principal", "destination": "Annexe"})
        self.assertEqual(response.status_code, 201)
        self.assertEqual(Balance.objects.get(product_id=self.product, location__name="Annexe").quantity, 4)
        self.assertEqual(self.sell("V4", 2).status_code, 201)
        sale = Sale.objects.get(reference="V4")
        self.assertEqual(self.post("refunds", {"sale": sale.id, "reason": "Retour"}).status_code, 201)
        self.assertEqual(Balance.objects.get(product_id=self.product, location__name="Principal").quantity, 6)
        self.assertEqual(self.post("refunds", {"sale": sale.id, "reason": "Retour"}).status_code, 400)
        self.assertEqual(self.client.get("/api/dashboard/").json()["sales"], 0)

    def test_credit_and_settlement(self):
        self.receive()
        self.assertEqual(self.post("sales", {"reference": "C1", "payment_method": "À crédit",
            "lines": [{"product": self.product, "quantity": 2}]}).status_code, 400)
        contact = self.post("contacts", {"name": "Client", "kind": "client"}).json()["id"]
        response = self.post("sales", {"reference": "C1", "payment_method": "À crédit", "contact": contact,
            "lines": [{"product": self.product, "quantity": 2}]})
        self.assertEqual(response.status_code, 201)
        sale = response.json()["id"]
        self.assertEqual(self.post("settlements", {"sale": sale, "amount": "3", "method": "Espèces"}).status_code, 201)
        self.assertEqual(self.post("settlements", {"sale": sale, "amount": "6", "method": "Espèces"}).status_code, 400)
        self.assertEqual(self.client.get("/api/dashboard/").json()["receivables"], "5.00")

    def test_subscription_lifecycle(self):
        plan = self.post("plans", {"name": "Business", "monthly_price": "20", "annual_price": "200", "location_limit": 3}).json()["id"]
        response = self.post("subscriptions", {"company_name": "Entreprise", "plan": plan, "starts": "2026-01-01", "ends": "2026-12-31"})
        self.assertEqual(response.status_code, 201)
        self.assertEqual(self.post("subscriptions", {"cancel": response.json()["id"]}).status_code, 201)
        self.assertEqual(self.client.get("/api/subscriptions/").json()[0]["status"], "Annulé")

    def test_operation_receipt_replays_without_duplicate(self):
        payload = {"operation_id": "expense-001", "label": "Transport", "amount": "7.00"}
        first = self.post("expenses", payload)
        second = self.post("expenses", payload)
        self.assertEqual(first.json(), second.json())
        self.assertEqual(len(self.client.get("/api/expenses/").json()), 1)

    def test_changed_price_rejects_offline_sale(self):
        self.receive()
        response = self.post("sales", {"reference": "OLD", "lines": [
            {"product": self.product, "quantity": 1, "unit_price": "3.00"}]})
        self.assertEqual(response.status_code, 400)
        self.assertEqual(Sale.objects.count(), 0)
        self.assertEqual(Balance.objects.get(product_id=self.product).quantity, 10)

    def test_discount_tax_and_mixed_payment(self):
        self.receive()
        payload = {"reference": "M1", "lines": [{"product": self.product, "quantity": 5}],
                   "discount_rate": "10", "tax_rate": "16", "payment_method": "Mixte",
                   "payment_parts": [{"method": "Espèces", "amount": "10"}, {"method": "Carte", "amount": "10.88"}]}
        response = self.post("sales", payload)
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()["total"], "20.88")
        self.assertEqual(self.client.get("/api/dashboard/").json()["revenue"], "18.00")

    def test_mobile_request_stays_unconfigured(self):
        self.receive()
        self.sell("MM1", 2)
        sale = Sale.objects.get(reference="MM1")
        response = self.post("payment-requests", {"sale": sale.id, "provider": "M-Pesa", "amount": "8"})
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()["status"], "À configurer")
        self.assertEqual(self.post("payment-requests", {"sale": sale.id, "provider": "Inconnu", "amount": "8"}).status_code, 400)

    def test_cash_closure_and_invoice(self):
        session = self.post("cash-sessions", {"location": "Principal", "opening": "100"}).json()["id"]
        self.receive()
        sale = self.sell("CAISSE", 2).json()["id"]
        from .models import Sale
        self.assertEqual(Sale.objects.get(pk=sale).cash_session_id, session)
        result = self.post("cash-sessions", {"close": session, "counted": "108"})
        self.assertEqual(result.status_code, 201)
        row = self.client.get("/api/cash-sessions/").json()[0]
        self.assertEqual(row["expected"], "108.00")
        response = self.client.get(f"/api/invoices/{sale}/")
        self.assertEqual(response["Content-Type"], "application/pdf")
        self.assertTrue(response.content.startswith(b"%PDF-1.4"))

    def test_supplier_lot_expiry_and_payment(self):
        supplier = self.post("contacts", {"name": "Grossiste", "kind": "supplier"}).json()["id"]
        purchase = self.post("purchases", {"reference": "A1", "supplier": supplier, "product": self.product,
            "location": "Principal", "quantity": 5, "unit_cost": "2.5", "lot": "L1", "expires": "2000-01-01"})
        self.assertEqual(purchase.status_code, 201)
        self.assertEqual(self.sell("EXPIRE", 1).status_code, 400)
        self.assertEqual(self.post("supplier-payments", {"purchase": purchase.json()["id"], "amount": "12.50", "method": "Espèces"}).status_code, 201)
        self.assertEqual(self.post("supplier-payments", {"purchase": purchase.json()["id"], "amount": "1", "method": "Espèces"}).status_code, 400)
        self.assertEqual(self.client.get("/api/lots/").json()[0]["quantity"], 5)

    def test_lot_transfer_and_refund(self):
        supplier = self.post("contacts", {"name": "Grossiste", "kind": "supplier"}).json()["id"]
        self.post("purchases", {"reference": "A2", "supplier": supplier, "product": self.product,
            "location": "Principal", "quantity": 5, "unit_cost": "2.5", "lot": "L2", "expires": "2099-01-01"})
        self.assertEqual(self.post("transfers", {"product": self.product, "quantity": 2,
            "location": "Principal", "destination": "Annexe"}).status_code, 201)
        sale = self.sell("LOT", 2).json()["id"]
        self.assertEqual(self.post("refunds", {"sale": sale, "reason": "Retour"}).status_code, 201)
        lots = self.client.get("/api/lots/").json()
        self.assertEqual(sum(l["quantity"] for l in lots), 5)

    def test_product_edit_and_platform(self):
        response = self.post("products", {"id": self.product, "name": "Riz blanc", "sku": "R01",
            "purchase_price": "2.5", "sale_price": "4.5"})
        self.assertEqual(response.status_code, 201)
        self.assertEqual(Product.objects.get(pk=self.product).name, "Riz blanc")
        self.assertEqual(self.client.get("/api/platform/").json()["active"], 0)

    def test_subscription_billing_renewal_and_payment(self):
        plan = self.post("plans", {"name": "Business", "monthly_price": "20", "annual_price": "200", "location_limit": 3}).json()["id"]
        subscription = self.post("subscriptions", {"company_name": "Entreprise", "plan": plan,
            "starts": "2026-01-01", "ends": "2026-01-31", "cycle": "monthly"}).json()["id"]
        invoice = self.client.get("/api/billing/").json()[0]
        self.assertEqual(invoice["amount"], "20.00")
        self.assertEqual(self.post("billing", {"invoice": invoice["id"], "amount": "20", "method": "Espèces"}).status_code, 201)
        self.assertEqual(self.post("billing", {"invoice": invoice["id"], "amount": "1", "method": "Espèces"}).status_code, 400)
        pdf = self.client.get(f"/api/subscription-invoices/{invoice['id']}/pdf/")
        self.assertTrue(pdf.content.startswith(b"%PDF"))
        self.assertEqual(self.post("renew", {"subscription": subscription, "cycle": "annual"}).status_code, 201)
        self.assertEqual(self.client.get("/api/billing/").json()[0]["amount"], "200.00")

    def test_trial_and_notification_read(self):
        plan = self.post("plans", {"name": "Starter", "monthly_price": "10", "annual_price": "100", "location_limit": 1}).json()["id"]
        self.post("subscriptions", {"company_name": "Essai", "plan": plan, "starts": "2026-01-01",
            "ends": "2099-01-01", "mode": "Essai"})
        self.assertEqual(self.client.get("/api/billing/").json(), [])
        notes = self.client.get("/api/notifications/").json()
        self.assertTrue(notes)
        key = notes[0]["key"]
        self.assertEqual(self.post("notifications", {"read": key}).status_code, 201)
        self.assertTrue(self.client.get("/api/notifications/").json()[0]["read"])
