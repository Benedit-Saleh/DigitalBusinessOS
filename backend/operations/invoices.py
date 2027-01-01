from decimal import Decimal
from textwrap import wrap
from django.http import HttpResponse, Http404
from django.conf import settings
from .models import Sale


def pdf_document(lines):
    """Generate a paginated A4 text PDF with the standard Helvetica font."""
    pages = [lines[i:i+48] for i in range(0, len(lines), 48)] or [[]]
    objects = [b"<< /Type /Catalog /Pages 2 0 R >>", b"", b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"]
    page_ids = []
    for page in pages:
        page_id = len(objects) + 1
        stream_id = page_id + 1
        page_ids.append(page_id)
        objects.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents {stream_id} 0 R >>".encode())
        stream = bytearray(b"BT /F1 11 Tf 45 795 Td 15 TL\n")
        for line in page:
            raw = str(line).encode("cp1252", "replace").replace(b"\\", b"\\\\").replace(b"(", b"\\(").replace(b")", b"\\)")
            stream.extend(b"(" + raw + b") Tj T*\n")
        stream.extend(b"ET")
        objects.append(f"<< /Length {len(stream)} >>\nstream\n".encode() + stream + b"\nendstream")
    kids = " ".join(f"{n} 0 R" for n in page_ids)
    objects[1] = f"<< /Type /Pages /Kids [{kids}] /Count {len(page_ids)} >>".encode()
    output = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for index, obj in enumerate(objects, 1):
        offsets.append(len(output))
        output.extend(f"{index} 0 obj\n".encode() + obj + b"\nendobj\n")
    xref = len(output)
    output.extend(f"xref\n0 {len(offsets)}\n0000000000 65535 f \n".encode())
    for offset in offsets[1:]:
        output.extend(f"{offset:010d} 00000 n \n".encode())
    output.extend(f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode())
    return bytes(output)


def invoice(request, sale_id):
    if request.method != "GET":
        return HttpResponse(status=405)
    try:
        sale = Sale.objects.select_related("location", "contact").get(pk=sale_id)
    except Sale.DoesNotExist:
        raise Http404
    currency = settings.BUSINESS_CURRENCY
    lines = ["DIGITAL BUSINESS OS", f"Facture {sale.reference}", f"Date : {sale.created_at:%Y-%m-%d %H:%M}",
             f"Établissement : {sale.location.name}", f"Client : {sale.contact.name if sale.contact else 'Comptant'}", ""]
    for line in sale.lines.select_related("product"):
        lines.extend(wrap(f"{line.product.name} | {line.quantity} x {line.unit_price} = {line.unit_price * line.quantity:.2f} {currency}", 85) or [""])
    lines += ["", f"Remise : {sale.discount_amount:.2f} {currency}", f"Taxe : {sale.tax_amount:.2f} {currency}",
              f"Total : {sale.total:.2f} {currency}", f"Mode déclaré : {sale.payment_method}"]
    if hasattr(sale, "refund"):
        lines.append("Vente remboursée")
    response = HttpResponse(pdf_document(lines), content_type="application/pdf")
    response["Content-Disposition"] = f'attachment; filename="facture-{sale.id}.pdf"'
    return response

def subscription_invoice(request, invoice_id):
    from .models import SubscriptionInvoice
    if request.method != "GET":
        return HttpResponse(status=405)
    try:
        invoice = SubscriptionInvoice.objects.select_related("subscription__plan").get(pk=invoice_id)
    except SubscriptionInvoice.DoesNotExist:
        raise Http404
    lines = ["DIGITAL MINDS", f"Facture {invoice.reference}", f"Entreprise : {invoice.subscription.company_name}",
             f"Forfait : {invoice.subscription.plan.name}", f"Période : {invoice.period_start} - {invoice.period_end}",
             f"Montant : {invoice.amount:.2f} {settings.BUSINESS_CURRENCY}"]
    response = HttpResponse(pdf_document(lines), content_type="application/pdf")
    response["Content-Disposition"] = f'attachment; filename="abonnement-{invoice.id}.pdf"'
    return response
