BEGIN;

-- Existing permissive policies still determine which vendor can write.
-- Restrict writes to drafts and require each assigned food to share its vendor.
CREATE POLICY "Menu item inserts require matching vendor and draft"
    ON public.menu_items AS RESTRICTIVE FOR INSERT TO authenticated
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.menus m
        JOIN public.food_items f ON f.vendor_id = m.vendor_id
        WHERE m.id = menu_items.menu_id AND NOT m.is_published
          AND f.id = menu_items.food_item_id
    ));

CREATE POLICY "Menu item updates require matching vendor and draft"
    ON public.menu_items AS RESTRICTIVE FOR UPDATE TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.menus m
        WHERE m.id = menu_items.menu_id AND NOT m.is_published
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.menus m
        JOIN public.food_items f ON f.vendor_id = m.vendor_id
        WHERE m.id = menu_items.menu_id AND NOT m.is_published
          AND f.id = menu_items.food_item_id
    ));

CREATE POLICY "Menu item deletes require draft"
    ON public.menu_items AS RESTRICTIVE FOR DELETE TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.menus m
        WHERE m.id = menu_items.menu_id AND NOT m.is_published
    ));

COMMIT;
