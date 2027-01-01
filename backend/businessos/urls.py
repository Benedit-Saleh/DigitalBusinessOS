import os
from pathlib import Path
from django.urls import path, re_path
from django.views.static import serve
from operations import views
from operations.invoices import invoice, subscription_invoice
from operations import billing

urlpatterns = [
    path("api/dashboard/", views.dashboard),
    path("api/platform/", views.platform),
    path("api/billing/", billing.billing),
    path("api/renew/", billing.renew),
    path("api/notifications/", billing.notifications),
    path("api/subscription-invoices/<int:invoice_id>/pdf/", subscription_invoice),
    path("api/cash-sessions/", views.cash_sessions),
    path("api/purchases/", views.purchases),
    path("api/supplier-payments/", views.supplier_payments),
    path("api/lots/", views.lots),
    path("api/invoices/<int:sale_id>/", invoice),
    path("api/products/", views.products),
    path("api/stock/", views.stock),
    path("api/sales/", views.sales),
    path("api/contacts/", views.contacts),
    path("api/expenses/", views.expenses),
    path("api/plans/", views.plans),
    path("api/transfers/", views.transfers),
    path("api/refunds/", views.refunds),
    path("api/settlements/", views.settlements),
    path("api/subscriptions/", views.subscriptions),
    path("api/payment-requests/", views.payment_requests),
]

# Flutter Web build, served by the local development server.
web_root = Path(os.environ.get("FLUTTER_WEB_ROOT", Path(__file__).resolve().parents[2] / "build" / "web"))
if web_root.is_dir():
    urlpatterns += [
        path("", serve, {"path": "index.html", "document_root": web_root}),
        re_path(r"^(?P<path>.+)$", serve, {"document_root": web_root}),
    ]
