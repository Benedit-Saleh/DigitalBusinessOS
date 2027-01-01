from django.db import models


class Location(models.Model):
    name = models.CharField(max_length=160, unique=True)


class Product(models.Model):
    name = models.CharField(max_length=200)
    sku = models.CharField(max_length=80, unique=True)
    category = models.CharField(max_length=120, blank=True)
    purchase_price = models.DecimalField(max_digits=16, decimal_places=2)
    sale_price = models.DecimalField(max_digits=16, decimal_places=2)
    minimum = models.PositiveIntegerField(default=0)
    unit = models.CharField(max_length=30, default="pièce")
    barcode = models.CharField(max_length=100, blank=True)
    variant_of = models.ForeignKey("self", null=True, blank=True, on_delete=models.PROTECT, related_name="variants")
    image_url = models.URLField(max_length=500, blank=True)


class Balance(models.Model):
    product = models.ForeignKey(Product, on_delete=models.PROTECT)
    location = models.ForeignKey(Location, on_delete=models.PROTECT)
    quantity = models.PositiveIntegerField(default=0)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["product", "location"], name="unique_balance")]


class Contact(models.Model):
    name = models.CharField(max_length=200)
    kind = models.CharField(max_length=12, choices=[("client", "Client"), ("supplier", "Fournisseur")])
    phone = models.CharField(max_length=60, blank=True)
    email = models.EmailField(blank=True)


class Sale(models.Model):
    reference = models.CharField(max_length=80, unique=True)
    location = models.ForeignKey(Location, on_delete=models.PROTECT)
    contact = models.ForeignKey(Contact, null=True, blank=True, on_delete=models.PROTECT)
    total = models.DecimalField(max_digits=18, decimal_places=2)
    cost = models.DecimalField(max_digits=18, decimal_places=2)
    payment_method = models.CharField(max_length=30)
    discount_amount = models.DecimalField(max_digits=18, decimal_places=2, default=0)
    tax_amount = models.DecimalField(max_digits=18, decimal_places=2, default=0)
    payment_parts = models.JSONField(default=list)
    cash_session = models.ForeignKey("CashSession", null=True, blank=True, on_delete=models.PROTECT)
    created_at = models.DateTimeField(auto_now_add=True)


class SaleLine(models.Model):
    sale = models.ForeignKey(Sale, related_name="lines", on_delete=models.PROTECT)
    product = models.ForeignKey(Product, on_delete=models.PROTECT)
    quantity = models.PositiveIntegerField()
    unit_price = models.DecimalField(max_digits=16, decimal_places=2)
    unit_cost = models.DecimalField(max_digits=16, decimal_places=2)


class Movement(models.Model):
    product = models.ForeignKey(Product, on_delete=models.PROTECT)
    location = models.ForeignKey(Location, on_delete=models.PROTECT)
    delta = models.IntegerField()
    reason = models.CharField(max_length=40)
    reference = models.CharField(max_length=80, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)


class Expense(models.Model):
    label = models.CharField(max_length=200)
    amount = models.DecimalField(max_digits=16, decimal_places=2)
    created_at = models.DateTimeField(auto_now_add=True)


class Plan(models.Model):
    name = models.CharField(max_length=80, unique=True)
    monthly_price = models.DecimalField(max_digits=16, decimal_places=2)
    annual_price = models.DecimalField(max_digits=16, decimal_places=2)
    location_limit = models.PositiveIntegerField()

class Refund(models.Model):
    cash_session = models.ForeignKey("CashSession", null=True, blank=True, on_delete=models.PROTECT)
    sale = models.OneToOneField(Sale, on_delete=models.PROTECT)
    reason = models.CharField(max_length=200)
    created_at = models.DateTimeField(auto_now_add=True)


class Settlement(models.Model):
    cash_session = models.ForeignKey("CashSession", null=True, blank=True, on_delete=models.PROTECT)
    sale = models.ForeignKey(Sale, related_name="settlements", on_delete=models.PROTECT)
    amount = models.DecimalField(max_digits=16, decimal_places=2)
    method = models.CharField(max_length=30)
    created_at = models.DateTimeField(auto_now_add=True)


class Subscription(models.Model):
    company_name = models.CharField(max_length=200)
    plan = models.ForeignKey(Plan, on_delete=models.PROTECT)
    starts = models.DateField()
    ends = models.DateField()
    cancelled = models.BooleanField(default=False)
    billing_cycle = models.CharField(max_length=12, default="monthly")
    trial = models.BooleanField(default=False)

class OperationReceipt(models.Model):
    operation_id = models.CharField(max_length=100, unique=True)
    route = models.CharField(max_length=80)
    result = models.JSONField(default=dict)

class PaymentRequest(models.Model):
    sale = models.ForeignKey(Sale, on_delete=models.PROTECT)
    provider = models.CharField(max_length=30)
    amount = models.DecimalField(max_digits=16, decimal_places=2)
    status = models.CharField(max_length=30, default="À configurer")
    created_at = models.DateTimeField(auto_now_add=True)

class CashSession(models.Model):
    location = models.ForeignKey(Location, on_delete=models.PROTECT)
    opening = models.DecimalField(max_digits=16, decimal_places=2)
    opened_at = models.DateTimeField(auto_now_add=True)
    closed_at = models.DateTimeField(null=True, blank=True)
    counted = models.DecimalField(max_digits=16, decimal_places=2, null=True, blank=True)
    expected = models.DecimalField(max_digits=18, decimal_places=2, null=True, blank=True)


class Lot(models.Model):
    product = models.ForeignKey(Product, on_delete=models.PROTECT)
    location = models.ForeignKey(Location, on_delete=models.PROTECT)
    code = models.CharField(max_length=80)
    expires = models.DateField(null=True, blank=True)
    quantity = models.PositiveIntegerField(default=0)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["product", "location", "code"], name="unique_lot_location")]


class SupplierPurchase(models.Model):
    supplier = models.ForeignKey(Contact, on_delete=models.PROTECT)
    reference = models.CharField(max_length=80, unique=True)
    product = models.ForeignKey(Product, on_delete=models.PROTECT)
    location = models.ForeignKey(Location, on_delete=models.PROTECT)
    quantity = models.PositiveIntegerField()
    unit_cost = models.DecimalField(max_digits=16, decimal_places=2)
    total = models.DecimalField(max_digits=18, decimal_places=2)
    created_at = models.DateTimeField(auto_now_add=True)


class SupplierPayment(models.Model):
    purchase = models.ForeignKey(SupplierPurchase, related_name="payments", on_delete=models.PROTECT)
    amount = models.DecimalField(max_digits=16, decimal_places=2)
    method = models.CharField(max_length=30)
    created_at = models.DateTimeField(auto_now_add=True)


class LotAllocation(models.Model):
    line = models.ForeignKey(SaleLine, related_name="lot_allocations", on_delete=models.PROTECT)
    lot = models.ForeignKey(Lot, on_delete=models.PROTECT)
    quantity = models.PositiveIntegerField()

class SubscriptionInvoice(models.Model):
    subscription = models.ForeignKey(Subscription, on_delete=models.PROTECT, related_name="invoices")
    reference = models.CharField(max_length=80, unique=True)
    period_start = models.DateField()
    period_end = models.DateField()
    amount = models.DecimalField(max_digits=16, decimal_places=2)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["subscription", "period_start"], name="unique_subscription_period")]


class BillingPayment(models.Model):
    invoice = models.ForeignKey(SubscriptionInvoice, on_delete=models.PROTECT, related_name="payments")
    amount = models.DecimalField(max_digits=16, decimal_places=2)
    method = models.CharField(max_length=30)
    created_at = models.DateTimeField(auto_now_add=True)


class NotificationRead(models.Model):
    key = models.CharField(max_length=160, unique=True)
    read_at = models.DateTimeField(auto_now=True)
