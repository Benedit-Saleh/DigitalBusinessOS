from dataclasses import dataclass


@dataclass(frozen=True)
class Provider:
    name: str

    def initiate(self, payment_request):
        raise NotImplementedError(f"Intégration {self.name} non configurée")

    def verify(self, payment_request):
        raise NotImplementedError(f"Intégration {self.name} non configurée")


PROVIDERS = {name: Provider(name) for name in ("M-Pesa", "Orange Money", "Airtel Money")}
