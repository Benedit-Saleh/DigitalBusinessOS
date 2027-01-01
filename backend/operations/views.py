from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
import json
from django.db import transaction, IntegrityError
from django.core.exceptions import ObjectDoesNotExist
from django.db.models import Sum, F, Count
from django.http import JsonResponse
from .business import consume_lots, active_session, expected_cash
from .serializers import ProductInput, ExpenseInput, validated
from .models import Product, Location, Balance, Movement, Contact, Sale, SaleLine, Expense, Plan


def money(value):
    try:
        n = Decimal(str(value))
        if not n.is_finite() or n < 0 or n > Decimal("999999999999.99") or n != n.quantize(Decimal(".01")):
            raise ValueError("Montant invalide")
        return n
    except InvalidOperation:
        raise ValueError("Montant invalide")


def integer(value, minimum=0):
    if isinstance(value, bool) or str(value) != str(int(value)) or not minimum <= int(value) <= 1000000000:
        raise ValueError("Quantité invalide")
    return int(value)


def label(value, limit=200):
    if not isinstance(value, str) or not value.strip() or len(value.strip()) > limit:
        raise ValueError("Libellé invalide")
    return value.strip()


def endpoint(fn):
    def wrapped(request):
        if request.method not in ("GET", "POST"):
            return JsonResponse({"error": "Méthode indisponible"}, status=405)
        try:
            data = json.loads(request.body) if request.method == "POST" else None
            if data is not None and not isinstance(data, dict):
                raise ValueError("Objet attendu")
            if data is not None and data.get("operation_id"):
                from .models import OperationReceipt
                operation_id = label(data["operation_id"], 100)
                route = request.path
                with transaction.atomic():
                    receipt, created = OperationReceipt.objects.get_or_create(operation_id=operation_id, defaults={"route": route})
                    if receipt.route != route:
                        raise ValueError("Identifiant d’opération déjà utilisé")
                    if created:
                        receipt.result = fn(data, request)
                        receipt.save(update_fields=["result"])
                    return JsonResponse(receipt.result, safe=False, status=201)
            return JsonResponse(fn(data, request), safe=False, status=201 if data is not None else 200)
        except (ValueError, TypeError, KeyError, OverflowError, IntegrityError, ObjectDoesNotExist) as exc:
            return JsonResponse({"error": str(exc) if not isinstance(exc, IntegrityError) else "Référence déjà utilisée"}, status=400)
    return wrapped


def location(data):
    name = label(data.get("location", "Principal"), 160)
    return Location.objects.get_or_create(name=name)[0]


def product_json(p):
    return {"id": p.id, "name": p.name, "sku": p.sku, "category": p.category,
            "purchase_price": str(p.purchase_price), "sale_price": str(p.sale_price),
            "minimum": p.minimum, "unit": p.unit, "barcode": p.barcode,
            "variant_of": p.variant_of_id, "image_url": p.image_url,
            "quantity": getattr(p, "quantity", 0) or 0}


@endpoint
def products(data, request):
    if data is not None:
        values = dict(validated(ProductInput, data))
        parent_id = values.get("variant_of_id")
        if parent_id:
            parent = Product.objects.get(pk=parent_id)
            if parent.variant_of_id:
                raise ValueError("La variante doit référencer un produit principal")
        if data.get("id"):
            p = Product.objects.get(pk=integer(data["id"], 1))
            if parent_id == p.id or (parent_id and p.variants.exists()):
                raise ValueError("Relation de variante invalide")
            for key, value in values.items():
                setattr(p, key, value)
            p.save()
        else:
            p = Product.objects.create(**values)
        return product_json(p)
    qs = Product.objects.annotate(quantity=Sum("balance__quantity")).order_by("name")
    q = request.GET.get("q", "").casefold()
    return [product_json(p) for p in qs if not q or q in (p.name + " " + p.sku + " " + p.barcode).casefold()]


@endpoint
def stock(data, request):
    if data is not None:
        p = Product.objects.get(pk=integer(data["product"], 1))
        delta = int(data["delta"])
        if not delta or abs(delta) > 1000000000 or str(delta) != str(data["delta"]):
            raise ValueError("Mouvement invalide")
        reason = label(data.get("reason", "Ajustement"), 40)
        with transaction.atomic():
            loc = location(data)
            b, _ = Balance.objects.get_or_create(product=p, location=loc)
            if delta < 0:
                consume_lots(p, loc, -delta, include_expired=True)
            if not Balance.objects.filter(pk=b.pk, quantity__gte=max(0, -delta)).update(quantity=F("quantity") + delta):
                raise ValueError("Stock insuffisant")
            m = Movement.objects.create(product=p, location=loc, delta=delta, reason=reason)
        return {"id": m.id}
    return [{"id": m.id, "product": m.product.name, "location": m.location.name,
             "delta": m.delta, "reason": m.reason, "date": m.created_at.isoformat()}
            for m in Movement.objects.select_related("product", "location").order_by("-id")[:500]]


@endpoint
def sales(data, request):
    if data is not None:
        reference = label(data["reference"], 80)
        lines = data["lines"]
        if not isinstance(lines, list) or not lines or len(lines) > 500:
            raise ValueError("Panier invalide")
        method = label(data.get("payment_method", "Espèces"), 30)
        if method == "À crédit" and not data.get("contact"):
            raise ValueError("Un client est nécessaire pour une vente à crédit")
        with transaction.atomic():
            loc = location(data)
            contact = Contact.objects.get(pk=integer(data["contact"], 1), kind="client") if data.get("contact") else None
            session = active_session(data, loc)
            sale = Sale.objects.create(reference=reference, location=loc, contact=contact,
                                       total=0, cost=0, payment_method=method, cash_session=session)
            total = cost = Decimal("0")
            for line in lines:
                p = Product.objects.get(pk=integer(line["product"], 1))
                qty = integer(line["quantity"], 1)
                if "unit_price" in line and money(line["unit_price"]) != p.sale_price:
                    raise ValueError("Prix modifié pour " + p.name + " ; vérifiez la vente")
                allocations = consume_lots(p, loc, qty)
                if not Balance.objects.filter(product=p, location=loc, quantity__gte=qty).update(quantity=F("quantity") - qty):
                    raise ValueError("Stock insuffisant : " + p.name)
                sale_line = SaleLine.objects.create(sale=sale, product=p, quantity=qty, unit_price=p.sale_price, unit_cost=p.purchase_price)
                from .models import LotAllocation
                for lot, taken in allocations:
                    LotAllocation.objects.create(line=sale_line, lot=lot, quantity=taken)
                Movement.objects.create(product=p, location=loc, delta=-qty, reason="Vente", reference=reference)
                total += p.sale_price * qty
                cost += p.purchase_price * qty
            discount_rate = money(data.get("discount_rate", 0))
            tax_rate = money(data.get("tax_rate", 0))
            if discount_rate > 100 or tax_rate > 100:
                raise ValueError("Taux invalide")
            cent = Decimal(".01")
            discount = (total * discount_rate / 100).quantize(cent, rounding=ROUND_HALF_UP)
            tax = ((total - discount) * tax_rate / 100).quantize(cent, rounding=ROUND_HALF_UP)
            sale.total, sale.cost = money(total - discount + tax), money(cost)
            sale.discount_amount, sale.tax_amount = discount, tax
            if method == "Mixte":
                parts = data.get("payment_parts", [])
                if not isinstance(parts, list) or len(parts) < 2:
                    raise ValueError("Deux modes de paiement sont nécessaires")
                normalized = [{"method": label(part["method"], 30), "amount": str(money(part["amount"]))} for part in parts]
                if any(Decimal(p["amount"]) <= 0 for p in normalized) or sum(Decimal(p["amount"]) for p in normalized) != sale.total:
                    raise ValueError("Les paiements doivent couvrir le total")
                sale.payment_parts = normalized
            sale.save(update_fields=["total", "cost", "discount_amount", "tax_amount", "payment_parts"])
        return {"id": sale.id, "reference": reference, "total": str(sale.total)}
    return [{"id": s.id, "reference": s.reference, "total": str(s.total), "cost": str(s.cost),
             "location": s.location.name, "payment_method": s.payment_method, "date": s.created_at.isoformat(),
             "discount_amount": str(s.discount_amount), "tax_amount": str(s.tax_amount), "payment_parts": s.payment_parts,
             "refunded": hasattr(s, "refund"), "paid": str(s.settlements.aggregate(total=Sum("amount"))["total"] or 0),
             "lines": [{"product": l.product.name, "quantity": l.quantity, "unit_price": str(l.unit_price)} for l in s.lines.all()]}
            for s in Sale.objects.select_related("location").prefetch_related("lines__product").order_by("-id")[:500]]


@endpoint
def contacts(data, request):
    if data is not None:
        kind = data["kind"]
        if kind not in ("client", "supplier"):
            raise ValueError("Type invalide")
        values = {"name": label(data["name"]), "kind": kind,
                  "phone": str(data.get("phone", ""))[:60], "email": str(data.get("email", ""))[:254]}
        if data.get("id"):
            c = Contact.objects.get(pk=integer(data["id"], 1))
            if c.kind != kind:
                from .models import SupplierPurchase
                if Sale.objects.filter(contact=c).exists() or SupplierPurchase.objects.filter(supplier=c).exists():
                    raise ValueError("Type utilisé dans des opérations")
            for key, value in values.items():
                setattr(c, key, value)
            c.save()
        else:
            c = Contact.objects.create(**values)
        return {"id": c.id}
    return list(Contact.objects.order_by("name").values("id", "name", "kind", "phone", "email"))


@endpoint
def expenses(data, request):
    if data is not None:
        e = Expense.objects.create(**validated(ExpenseInput, data))
        return {"id": e.id}
    return [{"id": e.id, "label": e.label, "amount": str(e.amount), "date": e.created_at.isoformat()}
            for e in Expense.objects.order_by("-id")]


@endpoint
def plans(data, request):
    if data is not None:
        p, _ = Plan.objects.update_or_create(name=label(data["name"], 80), defaults={
            "monthly_price": money(data["monthly_price"]), "annual_price": money(data["annual_price"]),
            "location_limit": integer(data["location_limit"], 1)})
        return {"id": p.id}
    return [{"id": p.id, "name": p.name, "monthly_price": str(p.monthly_price),
             "annual_price": str(p.annual_price), "location_limit": p.location_limit} for p in Plan.objects.order_by("name")]


@endpoint
def dashboard(data, request):
    if data is not None:
        raise ValueError("Lecture seule")
    active = Sale.objects.filter(refund__isnull=True)
    sums = active.aggregate(total=Sum("total"), cost=Sum("cost"), tax=Sum("tax_amount"))
    revenue = (sums["total"] or Decimal(0)) - (sums["tax"] or Decimal(0))
    cost = sums["cost"] or Decimal(0)
    expense = Expense.objects.aggregate(total=Sum("amount"))["total"] or Decimal(0)
    from django.conf import settings
    from django.utils import timezone
    from datetime import timedelta
    from .models import Subscription, Settlement, SupplierPurchase, Lot
    inventory = Balance.objects.select_related("product", "location")
    valuation = sum((b.product.purchase_price * b.quantity for b in inventory), Decimal(0))
    credit = active.filter(payment_method="À crédit").aggregate(total=Sum("total"))["total"] or Decimal(0)
    collected = Settlement.objects.filter(sale__refund__isnull=True).aggregate(total=Sum("amount"))["total"] or Decimal(0)
    locations = list(active.values("location__name").annotate(total=Sum("total")).order_by("-total"))
    purchases_total = SupplierPurchase.objects.aggregate(v=Sum("total"))["v"] or Decimal(0)
    supplier_paid = SupplierPurchase.objects.aggregate(v=Sum("payments__amount"))["v"] or Decimal(0)
    expiring_lots = Lot.objects.filter(quantity__gt=0, expires__gte=timezone.localdate(),
        expires__lte=timezone.localdate() + timedelta(days=30)).count()
    expired_lots = Lot.objects.filter(quantity__gt=0, expires__lt=timezone.localdate()).count()
    expiring = Subscription.objects.filter(cancelled=False, ends__gte=timezone.localdate(),
        ends__lte=timezone.localdate() + timedelta(days=7)).count()
    def formatted(value):
        return format(value.quantize(Decimal(".01"), rounding=ROUND_HALF_UP), ".2f")
    for row in locations:
        row["total"] = formatted(row["total"])
    return {"currency": settings.BUSINESS_CURRENCY, "inventory_value": formatted(valuation),
            "payables": formatted(purchases_total - supplier_paid), "expiring_lots": expiring_lots,
            "expired_lots": expired_lots,
            "receivables": formatted(credit - collected), "locations": locations, "expiring": expiring,
            "revenue": formatted(revenue), "cost": formatted(cost), "expenses": formatted(expense),
            "estimated_profit": formatted(revenue - cost - expense), "sales": active.count(),
            "products": Product.objects.count(),
            "low_stock": sum(1 for p in Product.objects.annotate(q=Sum("balance__quantity")) if (p.q or 0) <= p.minimum),
            "popular": list(SaleLine.objects.filter(sale__refund__isnull=True).values("product__name").annotate(quantity=Sum("quantity")).order_by("-quantity")[:5])}

@endpoint
def transfers(data, request):
    if data is None:
        return [{"id": m.id, "product": m.product.name, "location": m.location.name,
                 "delta": m.delta, "reason": m.reason, "date": m.created_at.isoformat()}
                for m in Movement.objects.select_related("product", "location").filter(reason__in=["Transfert sortant", "Transfert entrant"]).order_by("-id")[:500]]
    p = Product.objects.get(pk=integer(data["product"], 1))
    qty = integer(data["quantity"], 1)
    origin = label(data["location"], 160)
    destination = label(data["destination"], 160)
    if origin == destination:
        raise ValueError("Les établissements doivent être différents")
    with transaction.atomic():
        src = Location.objects.get_or_create(name=origin)[0]
        dst = Location.objects.get_or_create(name=destination)[0]
        b, _ = Balance.objects.get_or_create(product=p, location=dst)
        allocations = consume_lots(p, src, qty, include_expired=True)
        if not Balance.objects.filter(product=p, location=src, quantity__gte=qty).update(quantity=F("quantity") - qty):
            raise ValueError("Stock insuffisant à l’origine")
        Balance.objects.filter(pk=b.pk).update(quantity=F("quantity") + qty)
        from .models import Lot
        for lot, taken in allocations:
            target, _ = Lot.objects.get_or_create(product=p, location=dst, code=lot.code, defaults={"expires": lot.expires})
            if target.expires != lot.expires:
                raise ValueError("Date d’expiration différente pour ce lot")
            Lot.objects.filter(pk=target.pk).update(quantity=F("quantity") + taken)
        Movement.objects.create(product=p, location=src, delta=-qty, reason="Transfert sortant")
        Movement.objects.create(product=p, location=dst, delta=qty, reason="Transfert entrant")
    return {"ok": True}


@endpoint
def refunds(data, request):
    from .models import Refund
    if data is None:
        return [{"reference": r.sale.reference, "amount": str(r.sale.total), "reason": r.reason,
                 "date": r.created_at.isoformat()} for r in Refund.objects.select_related("sale").order_by("-id")]
    with transaction.atomic():
        s = Sale.objects.select_for_update().get(pk=integer(data["sale"], 1))
        if Refund.objects.filter(sale=s).exists():
            raise ValueError("Vente déjà remboursée")
        r = Refund.objects.create(sale=s, reason=label(data["reason"]), cash_session=active_session(data, s.location))
        for line in s.lines.all():
            from .models import Lot
            for allocation in line.lot_allocations.all():
                Lot.objects.filter(pk=allocation.lot_id).update(quantity=F("quantity") + allocation.quantity)
            b, _ = Balance.objects.get_or_create(product=line.product, location=s.location)
            Balance.objects.filter(pk=b.pk).update(quantity=F("quantity") + line.quantity)
            Movement.objects.create(product=line.product, location=s.location, delta=line.quantity,
                                    reason="Retour", reference=s.reference)
    return {"id": r.id}


@endpoint
def settlements(data, request):
    from .models import Refund, Settlement
    if data is None:
        return [{"reference": p.sale.reference, "amount": str(p.amount), "method": p.method,
                 "date": p.created_at.isoformat()} for p in Settlement.objects.select_related("sale").order_by("-id")]
    with transaction.atomic():
        s = Sale.objects.select_for_update().get(pk=integer(data["sale"], 1))
        if s.payment_method != "À crédit" or Refund.objects.filter(sale=s).exists():
            raise ValueError("Vente non éligible")
        value = money(data["amount"])
        paid = s.settlements.aggregate(total=Sum("amount"))["total"] or Decimal(0)
        if value <= 0 or value > s.total - paid:
            raise ValueError("Montant supérieur au solde ou nul")
        p = Settlement.objects.create(sale=s, amount=value, method=label(data["method"], 30),
                                      cash_session=active_session(data, s.location))
    return {"id": p.id}


@endpoint
def subscriptions(data, request):
    from datetime import date, timedelta
    from .models import Subscription
    if data is None:
        today = date.today()
        return [{"id": s.id, "company_name": s.company_name, "plan": s.plan.name,
                 "starts": str(s.starts), "ends": str(s.ends), "cycle": s.billing_cycle, "trial": s.trial,
                 "status": "Annulé" if s.cancelled else "Expiré" if s.ends < today else "À venir" if s.starts > today else "Actif"}
                for s in Subscription.objects.select_related("plan").order_by("-id")]
    if data.get("cancel"):
        s = Subscription.objects.get(pk=integer(data["cancel"], 1))
        s.cancelled = True
        s.save(update_fields=["cancelled"])
        return {"id": s.id}
    plan = Plan.objects.get(pk=integer(data["plan"], 1))
    start = date.fromisoformat(data["starts"])
    end = date.fromisoformat(data["ends"])
    if end < start:
        raise ValueError("Période invalide")
    cycle = data.get("cycle", "monthly")
    if cycle not in ("monthly", "annual"):
        raise ValueError("Périodicité invalide")
    trial = data.get("mode") == "Essai"
    from .billing import issue_invoice
    with transaction.atomic():
        s = Subscription.objects.create(company_name=label(data["company_name"]), plan=plan, starts=start, ends=end,
                                        billing_cycle=cycle, trial=trial)
        if not trial:
            issue_invoice(s, start, end, cycle)
    return {"id": s.id}

@endpoint
def payment_requests(data, request):
    from .models import PaymentRequest, Refund
    from .payment_providers import PROVIDERS
    if data is None:
        return [{"id": p.id, "reference": p.sale.reference, "provider": p.provider,
                 "amount": str(p.amount), "status": p.status, "date": p.created_at.isoformat()}
                for p in PaymentRequest.objects.select_related("sale").order_by("-id")]
    provider = label(data["provider"], 30)
    if provider not in PROVIDERS:
        raise ValueError("Prestataire inconnu")
    sale = Sale.objects.get(pk=integer(data["sale"], 1))
    if Refund.objects.filter(sale=sale).exists():
        raise ValueError("Vente remboursée")
    amount = money(data["amount"])
    if amount <= 0 or amount > sale.total:
        raise ValueError("Montant invalide")
    p = PaymentRequest.objects.create(sale=sale, provider=provider, amount=amount)
    return {"id": p.id, "status": p.status}

@endpoint
def cash_sessions(data, request):
    from .models import CashSession
    from django.utils import timezone
    if data is None:
        return [{"id": s.id, "location": s.location.name, "opening": str(s.opening),
                 "opened_at": s.opened_at.isoformat(), "closed_at": s.closed_at.isoformat() if s.closed_at else None,
                 "expected": str(s.expected if s.closed_at else expected_cash(s)),
                 "counted": str(s.counted) if s.counted is not None else None}
                for s in CashSession.objects.select_related("location").order_by("-id")]
    with transaction.atomic():
        if data.get("close"):
            s = CashSession.objects.select_for_update().get(pk=integer(data["close"], 1))
            if s.closed_at:
                raise ValueError("Caisse déjà clôturée")
            s.expected = expected_cash(s)
            s.counted = money(data["counted"])
            s.closed_at = timezone.now()
            s.save(update_fields=["expected", "counted", "closed_at"])
        else:
            loc = location(data)
            Location.objects.select_for_update().get(pk=loc.pk)
            if CashSession.objects.filter(location=loc, closed_at__isnull=True).exists():
                raise ValueError("Une caisse est déjà ouverte dans cet établissement")
            s = CashSession.objects.create(location=loc, opening=money(data["opening"]))
    return {"id": s.id}


@endpoint
def purchases(data, request):
    from .models import SupplierPurchase, Lot
    from datetime import date
    if data is None:
        return [{"id": p.id, "reference": p.reference, "supplier": p.supplier.name, "product": p.product.name,
                 "location": p.location.name, "quantity": p.quantity, "total": str(p.total),
                 "paid": str(p.payments.aggregate(v=Sum("amount"))["v"] or 0), "date": p.created_at.isoformat()}
                for p in SupplierPurchase.objects.select_related("supplier", "product", "location").order_by("-id")]
    supplier = Contact.objects.get(pk=integer(data["supplier"], 1), kind="supplier")
    p = Product.objects.get(pk=integer(data["product"], 1))
    qty = integer(data["quantity"], 1)
    cost = money(data["unit_cost"])
    code = str(data.get("lot", "")).strip()
    if len(code) > 80:
        raise ValueError("Code de lot trop long")
    expiry = date.fromisoformat(data["expires"]) if data.get("expires") else None
    if expiry and not code:
        raise ValueError("Un code de lot est nécessaire pour une expiration")
    with transaction.atomic():
        loc = location(data)
        purchase = SupplierPurchase.objects.create(supplier=supplier, product=p, location=loc, quantity=qty,
            unit_cost=cost, total=money(cost * qty), reference=label(data["reference"], 80))
        b, _ = Balance.objects.get_or_create(product=p, location=loc)
        Balance.objects.filter(pk=b.pk).update(quantity=F("quantity") + qty)
        if code:
            lot, _ = Lot.objects.get_or_create(product=p, location=loc, code=code, defaults={"expires": expiry})
            if lot.expires != expiry:
                raise ValueError("Expiration différente pour ce lot")
            Lot.objects.filter(pk=lot.pk).update(quantity=F("quantity") + qty)
        Movement.objects.create(product=p, location=loc, delta=qty, reason="Achat fournisseur", reference=purchase.reference)
    return {"id": purchase.id}


@endpoint
def supplier_payments(data, request):
    from .models import SupplierPurchase, SupplierPayment
    if data is None:
        return [{"reference": p.purchase.reference, "amount": str(p.amount), "method": p.method,
                 "date": p.created_at.isoformat()} for p in SupplierPayment.objects.select_related("purchase").order_by("-id")]
    with transaction.atomic():
        purchase = SupplierPurchase.objects.select_for_update().get(pk=integer(data["purchase"], 1))
        amount = money(data["amount"])
        paid = purchase.payments.aggregate(v=Sum("amount"))["v"] or Decimal(0)
        if amount <= 0 or amount > purchase.total - paid:
            raise ValueError("Montant supérieur au solde ou nul")
        payment = SupplierPayment.objects.create(purchase=purchase, amount=amount, method=label(data["method"], 30))
    return {"id": payment.id}


@endpoint
def lots(data, request):
    from .models import Lot
    if data is not None:
        raise ValueError("Lecture seule")
    return [{"product": l.product.name, "location": l.location.name, "code": l.code, "quantity": l.quantity,
             "expires": str(l.expires) if l.expires else None}
            for l in Lot.objects.select_related("product", "location").order_by("expires", "id")]

@endpoint
def platform(data, request):
    from .models import Subscription, PaymentRequest
    from django.utils import timezone
    if data is not None:
        raise ValueError("Lecture seule")
    today = timezone.localdate()
    active = Subscription.objects.filter(cancelled=False, starts__lte=today, ends__gte=today)
    return {"companies": Subscription.objects.values("company_name").distinct().count(),
            "active": active.count(), "expired": Subscription.objects.filter(ends__lt=today, cancelled=False).count(),
            "cancelled": Subscription.objects.filter(cancelled=True).count(),
            "pending_payments": PaymentRequest.objects.filter(status="À configurer").count(),
            "plans": list(active.values("plan__name").annotate(count=Count("id")))}
