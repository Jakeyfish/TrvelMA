-- Additive: old clients can omit these fields and existing agencies keep their type.
alter table public.travel_agencies
    add column partner_kind text not null default 'agency' check (partner_kind in ('agency', 'intermediary')),
    add column partner_notes text not null default '' check (char_length(partner_notes) <= 512);
