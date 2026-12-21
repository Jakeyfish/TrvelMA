-- Keep phone readable by previous clients. Ordered JSON text also travels through local archives.
alter table public.travel_agencies add column partner_contacts text not null default '[]'
  check (jsonb_typeof(partner_contacts::jsonb) = 'array');
