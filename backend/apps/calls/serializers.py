from rest_framework import serializers


class CdrImportSerializer(serializers.Serializer):
    organization_slug = serializers.SlugField()
    rows = serializers.ListField(child=serializers.DictField(), max_length=5000)

