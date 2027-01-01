from calendar import monthrange
from datetime import timedelta
from decimal import Decimal
from uuid import uuid4
from django.db import transaction
from django.db.models import Sum
from django.utils import timezone
from .models import Subscription, SubscriptionInvoice, BillingPayment, NotificationRead, Product, Lot, PaymentRequest
from .views import endpoint, integer, money, label


def issue_invoice(subscription, start, end, cycle):
    price = subscription.plan.monthly_price if cycle == "monthly" else subscription.plan.annual_price
    return SubscriptionInvoice.objects.create(subscription=subscription, reference="AB-" + uuid4().hex[:20].upper(),
        period_start=start, period_end=end, amount=price)


def next_period_end(start, cycle):
    months = 1 if cycle == "monthly" else 12
    index = start.year * 12 + start.month - 1 + months
    year, month = divmod(index, 12)
    month += 1
    return start.replace(year=year, month=month, day=min(start.day, monthrange(year, month)[1])) - timedelta(days=1)


@endpoint
def billing(data, request):
    if data is None:
        return [{"id": i.id, "reference": i.reference, "company": i.subscription.company_name,
                 "plan": i.subscription.plan.name, "start": str(i.period_start), "end": str(i.period_end),
                 "amount": str(i.amount), "paid": str(i.payments.aggregate(v=Sum("amount"))["v"] or Decimal(0))}
                for i in SubscriptionInvoice.objects.select_related("subscription__plan").order_by("-id")]
    with transaction.atomic():
        invoice = SubscriptionInvoice.objects.select_for_update().get(pk=integer(data["invoice"], 1))
        amount = money(data["amount"])
        paid = invoice.payments.aggregate(v=Sum("amount"))["v"] or Decimal(0)
        if amount <= 0 or amount > invoice.amount - paid:
            raise ValueError("Montant supérieur au solde ou nul")
        p = BillingPayment.objects.create(invoice=invoice, amount=amount, method=label(data["method"], 30))
    return {"id": p.id}


@endpoint
def renew(data, request):
    if data is None:
        raise ValueError("Écriture requise")
    with transaction.atomic():
        s = Subscription.objects.select_for_update().select_related("plan").get(pk=integer(data["subscription"], 1))
        if s.cancelled:
            raise ValueError("Abonnement annulé")
        cycle = data.get("cycle", s.billing_cycle)
        if cycle not in ("monthly", "annual"):
            raise ValueError("Périodicité invalide")
        start = max(timezone.localdate(), s.ends + timedelta(days=1))
        end = next_period_end(start, cycle)
        invoice = issue_invoice(s, start, end, cycle)
        s.ends, s.billing_cycle, s.trial = end, cycle, False
        s.save(update_fields=["ends", "billing_cycle", "trial"])
    return {"id": invoice.id, "reference": invoice.reference, "ends": str(end)}


@endpoint
def notifications(data, request):
    today = timezone.localdate()
    entries = []
    for p in Product.objects.annotate(q=Sum("balance__quantity")):
        if (p.q or 0) <= p.minimum:
            entries.append({"key": f"stock:{p.id}:{today}", "title": "Stock bas", "detail": p.name})
    for lot in Lot.objects.filter(quantity__gt=0, expires__isnull=False, expires__lte=today + timedelta(days=30)).select_related("product"):
        entries.append({"key": f"lot:{lot.id}:{today}", "title": "Lot expiré" if lot.expires < today else "Expiration proche",
                        "detail": f"{lot.product.name} · {lot.code} · {lot.expires}"})
    for s in Subscription.objects.filter(cancelled=False, ends__lte=today + timedelta(days=7)):
        entries.append({"key": f"subscription:{s.id}:{s.ends}", "title": "Échéance d’abonnement",
                        "detail": f"{s.company_name} · {s.ends}"})
    for p in PaymentRequest.objects.filter(status="À configurer").select_related("sale"):
        entries.append({"key": f"payment:{p.id}", "title": "Paiement à configurer", "detail": p.sale.reference + " · " + p.provider})
    if data is not None:
        key = label(data["read"], 160)
        if not any(e["key"] == key for e in entries):
            raise ValueError("Notification inconnue")
        NotificationRead.objects.get_or_create(key=key)
        return {"ok": True}
    read = set(NotificationRead.objects.values_list("key", flat=True))
    return [{**e, "read": e["key"] in read} for e in entries]
