REVOKE INSERT, UPDATE ON public.profiles FROM authenticated;
DROP POLICY IF EXISTS "People can create their own profile" ON public.profiles;
DROP POLICY IF EXISTS "People can update their own profile" ON public.profiles;

CREATE OR REPLACE FUNCTION public.has_seating_role(_user_id uuid, _role text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT _user_id = auth.uid() AND EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = auth.uid() AND role = _role)
$$;
REVOKE EXECUTE ON FUNCTION public.has_seating_role(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.has_seating_role(uuid, text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.guard_booking_seat()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
  booked_table smallint;
  booking_status text;
  seat_count integer;
BEGIN
  SELECT table_number, status INTO booked_table, booking_status FROM public.bookings WHERE id = NEW.booking_id FOR UPDATE;
  IF NOT FOUND OR booking_status NOT IN ('confirmed', 'cancelled') THEN RAISE EXCEPTION 'This booking is not active.'; END IF;
  IF booking_status = 'confirmed' AND NEW.table_number <> booked_table THEN RAISE EXCEPTION 'Seat must belong to the booking table.'; END IF;
  SELECT count(*) INTO seat_count FROM public.booking_seats WHERE booking_id = NEW.booking_id AND id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::uuid);
  IF seat_count >= 8 THEN RAISE EXCEPTION 'A table cannot have more than eight assigned seats.'; END IF;
  RETURN NEW;
END;
$$;

ALTER TABLE public.exchange_requests ADD COLUMN accepted_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT;
ALTER TABLE public.exchange_requests ADD COLUMN accepted_at timestamptz;
ALTER TABLE public.exchange_requests ADD COLUMN declined_at timestamptz;

CREATE OR REPLACE FUNCTION public.get_table_map()
RETURNS TABLE(table_number smallint, side text, booking_type text, occupied_seats integer, wheelchair_access boolean, pending_exchange boolean, temporarily_locked boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT n::smallint,
    CASE WHEN n <= 25 THEN 'bride' ELSE 'groom' END,
    b.booking_type,
    COALESCE(s.seat_count, 0),
    CASE WHEN (select auth.uid()) IS NOT NULL THEN COALESCE(b.wheelchair_access, false) ELSE false END,
    COALESCE(x.pending_exchange, false),
    COALESCE(x.temporarily_locked, false)
  FROM generate_series(1, 50) AS n
  LEFT JOIN public.bookings b ON b.table_number = n AND b.status = 'confirmed'
  LEFT JOIN LATERAL (SELECT count(*)::integer AS seat_count FROM public.booking_seats bs WHERE bs.booking_id = b.id) s ON true
  LEFT JOIN LATERAL (
    SELECT bool_or(er.target_booking_id = b.id) AS pending_exchange, true AS temporarily_locked
    FROM public.exchange_requests er
    WHERE er.status = 'pending' AND er.expires_at > now() AND (er.source_booking_id = b.id OR er.target_booking_id = b.id)
    HAVING count(*) > 0
  ) x ON true
  ORDER BY n
$$;

CREATE OR REPLACE FUNCTION public.request_table_exchange(p_source_booking_id uuid, p_target_table_number integer)
RETURNS TABLE(exchange_id uuid, target_phone text, source_count integer, target_count integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  caller uuid := auth.uid();
  source_row public.bookings%ROWTYPE;
  target_row public.bookings%ROWTYPE;
  source_count_value integer;
  target_count_value integer;
  target_verified boolean;
  new_exchange_id uuid;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Sign in before requesting an exchange.'; END IF;
  SELECT * INTO source_row FROM public.bookings WHERE id = p_source_booking_id AND owner_id = caller AND status = 'confirmed';
  IF NOT FOUND THEN RAISE EXCEPTION 'Your active booking could not be found.'; END IF;
  SELECT * INTO target_row FROM public.bookings WHERE table_number = p_target_table_number AND status = 'confirmed';
  IF NOT FOUND THEN RAISE EXCEPTION 'That table is no longer occupied.'; END IF;
  PERFORM 1 FROM public.bookings WHERE id IN (source_row.id, target_row.id) ORDER BY table_number FOR UPDATE;
  SELECT * INTO source_row FROM public.bookings WHERE id = p_source_booking_id AND owner_id = caller AND status = 'confirmed';
  SELECT * INTO target_row FROM public.bookings WHERE table_number = p_target_table_number AND status = 'confirmed';
  IF source_row.id IS NULL OR target_row.id IS NULL THEN RAISE EXCEPTION 'One of these bookings changed. Refresh the table map and try again.'; END IF;
  IF target_row.owner_id = caller THEN RAISE EXCEPTION 'Choose another family’s table.'; END IF;
  SELECT count(*)::integer INTO source_count_value FROM public.booking_seats WHERE booking_id = source_row.id;
  SELECT count(*)::integer INTO target_count_value FROM public.booking_seats WHERE booking_id = target_row.id;
  IF source_count_value = 0 OR target_count_value = 0 OR source_count_value <> target_count_value THEN RAISE EXCEPTION 'Exchange requires equal, non-empty member counts.'; END IF;
  SELECT phone_verified INTO target_verified FROM public.profiles WHERE user_id = target_row.owner_id;
  IF NOT COALESCE(target_verified, false) THEN RAISE EXCEPTION 'The target family has no verified mobile number for WhatsApp.'; END IF;
  UPDATE public.exchange_requests SET status = 'expired', updated_at = now()
    WHERE status = 'pending' AND expires_at <= now()
      AND (source_booking_id IN (source_row.id, target_row.id) OR target_booking_id IN (source_row.id, target_row.id));
  IF EXISTS (SELECT 1 FROM public.exchange_requests er WHERE er.status = 'pending' AND er.expires_at > now() AND (er.source_booking_id IN (source_row.id, target_row.id) OR er.target_booking_id IN (source_row.id, target_row.id))) THEN
    RAISE EXCEPTION 'One of these tables already has a pending exchange.';
  END IF;
  INSERT INTO public.exchange_requests(source_booking_id, target_booking_id, requester_id, target_owner_id)
  VALUES (source_row.id, target_row.id, caller, target_row.owner_id)
  RETURNING id INTO new_exchange_id;
  RETURN QUERY SELECT new_exchange_id, (SELECT phone_e164 FROM public.profiles WHERE user_id = target_row.owner_id), source_count_value, target_count_value;
END;
$$;

DROP FUNCTION public.respond_table_exchange(uuid, boolean);
CREATE FUNCTION public.respond_table_exchange(p_exchange_id uuid, p_accept boolean)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  caller uuid := auth.uid();
  request_row public.exchange_requests%ROWTYPE;
  source_row public.bookings%ROWTYPE;
  target_row public.bookings%ROWTYPE;
  source_count_value integer;
  target_count_value integer;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Sign in before responding.'; END IF;
  SELECT * INTO request_row FROM public.exchange_requests WHERE id = p_exchange_id FOR UPDATE;
  IF NOT FOUND OR request_row.target_owner_id <> caller THEN RAISE EXCEPTION 'Only the receiving family can accept or decline this exchange.'; END IF;
  IF request_row.status <> 'pending' THEN RETURN request_row.status; END IF;
  IF request_row.expires_at <= now() THEN
    UPDATE public.exchange_requests SET status = 'expired', updated_at = now() WHERE id = p_exchange_id;
    RETURN 'expired';
  END IF;
  PERFORM 1 FROM public.bookings WHERE id IN (request_row.source_booking_id, request_row.target_booking_id) ORDER BY table_number FOR UPDATE;
  SELECT * INTO source_row FROM public.bookings WHERE id = request_row.source_booking_id AND status = 'confirmed';
  SELECT * INTO target_row FROM public.bookings WHERE id = request_row.target_booking_id AND status = 'confirmed';
  IF source_row.id IS NULL OR target_row.id IS NULL THEN RAISE EXCEPTION 'Both bookings must still be active.'; END IF;
  SELECT count(*)::integer INTO source_count_value FROM public.booking_seats WHERE booking_id = source_row.id;
  SELECT count(*)::integer INTO target_count_value FROM public.booking_seats WHERE booking_id = target_row.id;
  IF source_count_value = 0 OR source_count_value <> target_count_value THEN RAISE EXCEPTION 'The bookings no longer have equal member counts.'; END IF;
  IF NOT p_accept THEN
    UPDATE public.exchange_requests SET status = 'declined', declined_at = now(), updated_at = now() WHERE id = p_exchange_id;
    RETURN 'declined';
  END IF;
  SET CONSTRAINTS booking_seats_table_seat_unique DEFERRED;
  UPDATE public.bookings SET status = 'cancelled', updated_at = now() WHERE id IN (source_row.id, target_row.id);
  UPDATE public.booking_seats SET table_number = target_row.table_number WHERE booking_id = source_row.id;
  UPDATE public.booking_seats SET table_number = source_row.table_number WHERE booking_id = target_row.id;
  UPDATE public.bookings SET table_number = target_row.table_number, status = 'confirmed', updated_at = now() WHERE id = source_row.id;
  UPDATE public.bookings SET table_number = source_row.table_number, status = 'confirmed', updated_at = now() WHERE id = target_row.id;
  UPDATE public.exchange_requests SET status = 'completed', accepted_by = caller, accepted_at = now(), updated_at = now() WHERE id = p_exchange_id;
  RETURN 'completed';
END;
$$;
GRANT EXECUTE ON FUNCTION public.respond_table_exchange(uuid, boolean) TO authenticated;

DROP FUNCTION public.get_my_exchanges();
CREATE FUNCTION public.get_my_exchanges()
RETURNS TABLE(exchange_id uuid, source_table smallint, target_table smallint, requester_id uuid, target_owner_id uuid, status text, expires_at timestamptz, created_at timestamptz, is_incoming boolean, accepted_by uuid, accepted_at timestamptz, declined_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in before viewing exchanges.'; END IF;
  RETURN QUERY SELECT er.id, sb.table_number, tb.table_number, er.requester_id, er.target_owner_id,
    CASE WHEN er.status = 'pending' AND er.expires_at <= now() THEN 'expired' ELSE er.status END,
    er.expires_at, er.created_at, er.target_owner_id = auth.uid(), er.accepted_by, er.accepted_at, er.declined_at
  FROM public.exchange_requests er
  JOIN public.bookings sb ON sb.id = er.source_booking_id
  JOIN public.bookings tb ON tb.id = er.target_booking_id
  WHERE er.requester_id = auth.uid() OR er.target_owner_id = auth.uid() OR public.has_seating_role(auth.uid(), 'admin')
  ORDER BY er.created_at DESC;
END;
$$;
GRANT EXECUTE ON FUNCTION public.get_my_exchanges() TO authenticated;

DROP FUNCTION public.get_admin_exchanges();
CREATE FUNCTION public.get_admin_exchanges()
RETURNS TABLE(exchange_id uuid, source_table smallint, target_table smallint, requester_id uuid, target_owner_id uuid, status text, expires_at timestamptz, created_at timestamptz, accepted_by uuid, accepted_at timestamptz, declined_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_seating_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Administrator access is required.'; END IF;
  RETURN QUERY SELECT er.id, sb.table_number, tb.table_number, er.requester_id, er.target_owner_id,
    CASE WHEN er.status = 'pending' AND er.expires_at <= now() THEN 'expired' ELSE er.status END,
    er.expires_at, er.created_at, er.accepted_by, er.accepted_at, er.declined_at
  FROM public.exchange_requests er
  JOIN public.bookings sb ON sb.id = er.source_booking_id
  JOIN public.bookings tb ON tb.id = er.target_booking_id
  ORDER BY er.created_at DESC;
END;
$$;
GRANT EXECUTE ON FUNCTION public.get_admin_exchanges() TO authenticated;