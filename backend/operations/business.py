from decimal import Decimal
from django.db.models import F, Sum
from django.utils import timezone
from .models import Balance, Lot, CashSession


def consume_lots(product, location, quantity, include_expired=False):
    """Consume tracked stock by expiry, followed by untracked stock."""
    balance = Balance.objects.select_for_update().filter(product=product, location=location).first()
    if not balance or balance.quantity < quantity:
        raise ValueError("Stock insuffisant : " + product.name)
    lots = list(Lot.objects.select_for_update().filter(product=product, location=location, quantity__gt=0)
                .order_by(F("expires").asc(nulls_last=True), "id"))
    untracked = balance.quantity - sum(l.quantity for l in lots)
    if untracked < 0:
        raise ValueError("Stock de lots incohérent")
    remaining = quantity
    allocations = []
    for lot in lots:
        if not include_expired and lot.expires and lot.expires < timezone.localdate():
            continue
        take = min(remaining, lot.quantity)
        if take:
            Lot.objects.filter(pk=lot.pk).update(quantity=F("quantity") - take)
            allocations.append((lot, take))
            remaining -= take
        if not remaining:
            break
    if remaining > untracked:
        raise ValueError("Stock utilisable insuffisant : " + product.name)
    return allocations


def active_session(data, location):
    if not data.get("cash_session"):
        current = CashSession.objects.select_for_update().filter(location=location, closed_at__isnull=True).first()
        if not current and CashSession.objects.filter(location=location).exists():
            raise ValueError("Ouvrez une caisse pour cet établissement")
        return current
    session = CashSession.objects.select_for_update().get(pk=int(data["cash_session"]))
    if session.closed_at or session.location_id != location.id:
        raise ValueError("Caisse fermée ou établissement différent")
    return session


def cash_part(sale):
    if sale.payment_method == "Espèces":
        return sale.total
    if sale.payment_method == "Mixte":
        return sum((Decimal(p["amount"]) for p in sale.payment_parts if p["method"] == "Espèces"), Decimal(0))
    if sale.payment_method == "À crédit":
        return sale.settlements.filter(method="Espèces").aggregate(v=Sum("amount"))["v"] or Decimal(0)
    return Decimal(0)


def expected_cash(session):
    sales_cash = Decimal(0)
    from .models import Sale, Refund, Settlement
    for sale in Sale.objects.filter(cash_session=session).exclude(payment_method="À crédit"):
        sales_cash += cash_part(sale)
    collected = Settlement.objects.filter(cash_session=session, method="Espèces").aggregate(v=Sum("amount"))["v"] or Decimal(0)
    returned = sum((cash_part(r.sale) for r in Refund.objects.filter(cash_session=session).select_related("sale")), Decimal(0))
    return session.opening + sales_cash + collected - returned
