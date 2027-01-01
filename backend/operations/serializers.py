from rest_framework import serializers


class ProductInput(serializers.Serializer):
    name = serializers.CharField(max_length=200)
    sku = serializers.CharField(max_length=80)
    category = serializers.CharField(max_length=120, allow_blank=True, default="")
    purchase_price = serializers.DecimalField(max_digits=16, decimal_places=2, min_value=0)
    sale_price = serializers.DecimalField(max_digits=16, decimal_places=2, min_value=0)
    minimum = serializers.IntegerField(min_value=0, default=0)
    unit = serializers.CharField(max_length=30, default="pièce")
    barcode = serializers.CharField(max_length=100, allow_blank=True, default="")
    image_url = serializers.URLField(max_length=500, allow_blank=True, default="")
    variant_of_id = serializers.IntegerField(min_value=1, required=False, allow_null=True)


class ExpenseInput(serializers.Serializer):
    label = serializers.CharField(max_length=200)
    amount = serializers.DecimalField(max_digits=16, decimal_places=2, min_value=0)


def validated(schema, data):
    serializer = schema(data=data)
    if not serializer.is_valid():
        raise ValueError(str(serializer.errors))
    return serializer.validated_data
