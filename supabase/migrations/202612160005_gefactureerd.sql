-- Werkbon: status 'gefactureerd' toevoegen.
-- Aparte migratie zodat de nieuwe enumwaarde niet in dezelfde transactie wordt gebruikt.

alter type public.werkbon_status add value if not exists 'gefactureerd';
