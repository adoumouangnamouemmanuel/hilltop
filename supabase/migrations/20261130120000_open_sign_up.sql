-- Anyone can join: any email address, by email code or Google.
--
-- The sign-up hook used to limit new accounts to the school's email domains,
-- read from config access.allowedEmailDomains. It now only rejects a missing
-- address, and published configs no longer need a domain list.

create or replace function private.hook_before_user_created(event jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_email text := lower(trim(event -> 'user' ->> 'email'));
begin
  if v_email is null or v_email = '' or split_part(v_email, '@', 2) = '' then
    return jsonb_build_object('error', jsonb_build_object('http_code', 400, 'message', 'An email address is required.'));
  end if;
  return '{}'::jsonb;
end;
$$;

create or replace function public.validate_config_release()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_key text;
  -- Sections the database reads must be there; newer optional ones fall back to the app's defaults.
  v_required text[] := array['brand', 'access', 'payments', 'offers', 'listings', 'saved', 'disputes', 'categories'];
  v_allowed text[] := v_required || array['version', 'publishedAt', 'fees', 'protection', 'boostPlans', 'pickupSpots', 'meetups',
    'conditions', 'events', 'features', 'reports', 'ranking', 'featured', 'search', 'announcement'];
begin
  -- Permission first, so nobody learns the rules without being allowed to publish.
  if not private.is_trusted_caller() and not private.has_permission('settings.publish') then
    raise exception 'Only admins with settings.publish can publish' using errcode = '42501';
  end if;
  for v_key in select jsonb_object_keys(new.config) loop
    if not v_key = any (v_allowed) then
      raise exception 'Config has an unknown section "%"', v_key using errcode = '23514';
    end if;
  end loop;
  foreach v_key in array v_required loop
    if not new.config ? v_key then
      raise exception 'Config is missing the "%" section', v_key using errcode = '23514';
    end if;
  end loop;
  foreach v_key in array array['brand', 'access', 'fees', 'payments', 'protection', 'meetups', 'events', 'features', 'offers',
    'listings', 'saved', 'reports', 'ranking', 'featured', 'disputes', 'search', 'announcement'] loop
    if new.config ? v_key and jsonb_typeof(new.config -> v_key) is distinct from 'object' then
      raise exception 'Config "%" must be an object', v_key using errcode = '23514';
    end if;
  end loop;
  foreach v_key in array array['boostPlans', 'pickupSpots', 'conditions', 'categories'] loop
    if new.config ? v_key and jsonb_typeof(new.config -> v_key) is distinct from 'array' then
      raise exception 'Config "%" must be a list', v_key using errcode = '23514';
    end if;
  end loop;

  -- What the database itself enforces from the config.
  if jsonb_typeof(new.config #> '{payments,inApp}') is distinct from 'boolean' then
    raise exception 'Config payments.inApp must be true or false' using errcode = '23514';
  end if;
  perform private.config_number(new.config, '{listings,maxPrice}', 0, 1000000);
  perform private.config_number(new.config, '{listings,maxActive}', 0, 500);
  perform private.config_number(new.config, '{listings,expiryDays}', 0, 365);
  perform private.config_number(new.config, '{offers,minRatio}', 0, 1);
  perform private.config_number(new.config, '{saved,maxItems}', 0, 5000);
  perform private.config_number(new.config, '{saved,maxSearches}', 0, 200);
  if jsonb_typeof(new.config #> '{listings,bannedWords}') is distinct from 'array' then
    raise exception 'Config listings.bannedWords must be a list' using errcode = '23514';
  end if;
  if jsonb_typeof(new.config #> '{disputes,reasons}') is distinct from 'array' or jsonb_array_length(new.config #> '{disputes,reasons}') = 0 then
    raise exception 'Config disputes.reasons must list at least one reason' using errcode = '23514';
  end if;
  if jsonb_array_length(new.config -> 'categories') = 0 then
    raise exception 'Config needs at least one category' using errcode = '23514';
  end if;
  return new;
end;
$$;
