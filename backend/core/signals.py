from django.db.models.signals import post_save, post_delete
from django.dispatch import receiver
from .models import Product, ProductVisualAid, ProductNotification

@receiver(post_save, sender=Product)
def product_saved(sender, instance, created, **kwargs):
    if created:
        ProductNotification.objects.create(
            product=instance,
            product_name=instance.name,
            notification_type='added',
            message=f"New product added: {instance.name}"
        )
    else:
        # Check if MRP changed (requires tracking previous value, usually via __init__ or separate logic)
        # For simplicity, we'll assume any save on product might be an MRP change or other update
        # unless we specifically track fields.
        # But wait, we can check if MRP changed if we use a library or manual tracking.
        # Let's just create a generic "updated" message if not created, 
        # or check if we can get the old value.
        # Actually, let's just log it as an update for now if it's not a new product.
        pass

@receiver(post_delete, sender=Product)
def product_deleted(sender, instance, **kwargs):
    ProductNotification.objects.create(
        product=None,
        product_name=instance.name,
        notification_type='deleted',
        message=f"Product deleted: {instance.name}"
    )

@receiver(post_save, sender=ProductVisualAid)
def visual_aid_saved(sender, instance, created, **kwargs):
    ProductNotification.objects.create(
        product=instance.product,
        product_name=instance.product.name,
        notification_type='visual_aid_changed',
        message=f"Visual aids updated for {instance.product.name}"
    )

@receiver(post_delete, sender=ProductVisualAid)
def visual_aid_deleted(sender, instance, **kwargs):
    if instance.product:
        ProductNotification.objects.create(
            product=instance.product,
            product_name=instance.product.name,
            notification_type='visual_aid_changed',
            message=f"A visual aid was removed from {instance.product.name}"
        )
