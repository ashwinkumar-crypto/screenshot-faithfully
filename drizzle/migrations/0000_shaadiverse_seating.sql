CREATE TABLE public.profiles (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  phone_e164 text,
  phone_verified boolean NOT NULL DEFAULT false,
  display_name text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "People can read their own profile" ON public.profiles FOR SELECT TO authenticated USING (user_id = (select auth.uid()));
CREATE POLICY "People can create their own profile" ON public.profiles FOR INSERT TO authenticated WITH CHECK (user_id = (select auth.uid()));
CREATE POLICY "People can update their own profile" ON public.profiles FOR UPDATE TO authenticated USING (user_id = (select auth.uid())) WITH CHECK (user_id = (select auth.uid()));

CREATE TABLE public.user_roles (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('admin')),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, role)
);
GRANT SELECT ON public.user_roles TO authenticated;
GRANT ALL ON public.user_roles TO service_role;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "People can read their own role" ON public.user_roles FOR SELECT TO authenticated USING (user_id = (select auth.uid()));

CREATE OR REPLACE FUNCTION public.has_seating_role(_user_id uuid, _role text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
$$;
REVOKE EXECUTE ON FUNCTION public.has_seating_role(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.has_seating_role(uuid, text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.sync_verified_mobile_profile()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO public.profiles (user_id, phone_e164, phone_verified, display_name, updated_at)
  VALUES (NEW.id, NEW.phone, NEW.phone_confirmed_at IS NOT NULL AND NEW.phone IS NOT NULL, COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.raw_user_meta_data->>'name'), now())
  ON CONFLICT (user_id) DO UPDATE SET
    phone_e164 = EXCLUDED.phone_e164,
    phone_verified = EXCLUDED.phone_verified,
    display_name = COALESCE(EXCLUDED.display_name, public.profiles.display_name),
    updated_at = now();
  RETURN NEW;
END;
$$;
CREATE TRIGGER sync_verified_mobile_profile_after_auth_change
AFTER INSERT OR UPDATE OF phone, phone_confirmed_at, raw_user_meta_data ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.sync_verified_mobile_profile();

CREATE TABLE public.bookings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  table_number smallint NOT NULL CHECK (table_number BETWEEN 1 AND 50),
  booking_type text NOT NULL CHECK (booking_type IN ('family', 'individual')),
  status text NOT NULL DEFAULT 'confirmed' CHECK (status IN ('confirmed', 'cancelled')),
  wheelchair_access boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX bookings_one_active_per_table ON public.bookings(table_number) WHERE status = 'confirmed';
CREATE INDEX bookings_owner_created_idx ON public.bookings(owner_id, created_at DESC);
CREATE INDEX bookings_status_table_idx ON public.bookings(status, table_number);
GRANT SELECT ON public.bookings TO authenticated;
GRANT ALL ON public.bookings TO service_role;
ALTER TABLE public.bookings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Owners and administrators can read bookings" ON public.bookings FOR SELECT TO authenticated USING (owner_id = (select auth.uid()) OR (select public.has_seating_role((select auth.uid()), 'admin')));

CREATE TABLE public.booking_seats (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id uuid NOT NULL REFERENCES public.bookings(id) ON DELETE CASCADE,
  table_number smallint NOT NULL CHECK (table_number BETWEEN 1 AND 50),
  seat_number smallint NOT NULL CHECK (seat_number BETWEEN 1 AND 8),
  guest_name text NOT NULL CHECK (length(trim(guest_name)) BETWEEN 1 AND 120),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT booking_seats_table_seat_unique UNIQUE (table_number, seat_number) DEFERRABLE INITIALLY IMMEDIATE,
  CONSTRAINT booking_seats_booking_seat_unique UNIQUE (booking_id, seat_number)
);
CREATE INDEX booking_seats_booking_idx ON public.booking_seats(booking_id, seat_number);
CREATE INDEX booking_seats_table_idx ON public.booking_seats(table_number);
GRANT SELECT ON public.booking_seats TO authenticated;
GRANT ALL ON public.booking_seats TO service_role;
ALTER TABLE public.booking_seats ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Owners and administrators can read assigned seats" ON public.booking_seats FOR SELECT TO authenticated USING (
  EXISTS (SELECT 1 FROM public.bookings b WHERE b.id = booking_id AND (b.owner_id = (select auth.uid()) OR (select public.has_seating_role((select auth.uid()), 'admin'))))
);

CREATE OR REPLACE FUNCTION public.guard_booking_seat()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
  booked_table smallint;
  seat_count integer;
BEGIN
  SELECT table_number INTO booked_table FROM public.bookings WHERE id = NEW.booking_id AND status = 'confirmed' FOR UPDATE;
  IF booked_table IS NULL THEN RAISE EXCEPTION 'This booking is not active.'; END IF;
  IF NEW.table_number <> booked_table THEN RAISE EXCEPTION 'Seat must belong to the booking table.'; END IF;
  SELECT count(*) INTO seat_count FROM public.booking_seats WHERE booking_id = NEW.booking_id AND id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::uuid);
  IF seat_count >= 8 THEN RAISE EXCEPTION 'A table cannot have more than eight assigned seats.'; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER guard_booking_seat_write BEFORE INSERT OR UPDATE ON public.booking_seats FOR EACH ROW EXECUTE FUNCTION public.guard_booking_seat();

CREATE TABLE public.exchange_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_booking_id uuid NOT NULL REFERENCES public.bookings(id) ON DELETE RESTRICT,
  target_booking_id uuid NOT NULL REFERENCES public.bookings(id) ON DELETE RESTRICT,
  requester_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  target_owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled', 'expired', 'completed')),
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '30 minutes'),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (source_booking_id <> target_booking_id)
);
CREATE INDEX exchange_requests_source_idx ON public.exchange_requests(source_booking_id, status, created_at DESC);
CREATE INDEX exchange_requests_target_idx ON public.exchange_requests(target_booking_id, status, created_at DESC);
CREATE INDEX exchange_requests_requester_idx ON public.exchange_requests(requester_id, created_at DESC);
CREATE INDEX exchange_requests_target_owner_idx ON public.exchange_requests(target_owner_id, created_at DESC);
CREATE UNIQUE INDEX exchange_requests_one_pending_per_source ON public.exchange_requests(source_booking_id) WHERE status = 'pending';
CREATE UNIQUE INDEX exchange_requests_one_pending_per_target ON public.exchange_requests(target_booking_id) WHERE status = 'pending';
GRANT SELECT ON public.exchange_requests TO authenticated;
GRANT ALL ON public.exchange_requests TO service_role;
ALTER TABLE public.exchange_requests ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Participants and administrators can read exchanges" ON public.exchange_requests FOR SELECT TO authenticated USING (
  requester_id = (select auth.uid()) OR target_owner_id = (select auth.uid()) OR (select public.has_seating_role((select auth.uid()), 'admin'))
);

CREATE OR REPLACE FUNCTION public.get_table_map()
RETURNS TABLE(table_number smallint, side text, booking_type text, occupied_seats integer, wheelchair_access boolean, pending_exchange boolean, temporarily_locked boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT n::smallint,
    CASE WHEN n <= 25 THEN 'bride' ELSE 'groom' END,
    b.booking_type,
    COALESCE(s.seat_count, 0),
    CASE WHEN (select auth.uid()) IS NOT NULL THEN COALESCE(b.wheelchair_access, false) ELSE false END,
    COALESCE(x.pending_exchange, false),
    COALESCE(x.pending_exchange, false)
  FROM generate_series(1, 50) AS n
  LEFT JOIN public.bookings b ON b.table_number = n AND b.status = 'confirmed'
  LEFT JOIN LATERAL (SELECT count(*)::integer AS seat_count FROM public.booking_seats bs WHERE bs.booking_id = b.id) s ON true
  LEFT JOIN LATERAL (
    SELECT true AS pending_exchange FROM public.exchange_requests er
    WHERE er.status = 'pending' AND er.expires_at > now() AND (er.source_booking_id = b.id OR er.target_booking_id = b.id)
    LIMIT 1
  ) x ON true
  ORDER BY n
$$;
GRANT EXECUTE ON FUNCTION public.get_table_map() TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.create_seating_booking(
  p_table_number integer, p_booking_type text, p_guest_names text[], p_wheelchair_access boolean DEFAULT false
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  caller uuid := auth.uid();
  new_booking_id uuid;
  expected integer;
  profile_ok boolean;
  guest_name text;
  seat_no integer := 1;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Sign in before booking a table.'; END IF;
  SELECT phone_verified INTO profile_ok FROM public.profiles WHERE user_id = caller;
  IF COALESCE(profile_ok, false) IS NOT TRUE THEN RAISE EXCEPTION 'Verify your registered mobile number before booking.'; END IF;
  IF p_table_number NOT BETWEEN 1 AND 50 THEN RAISE EXCEPTION 'Choose a valid table.'; END IF;
  IF p_booking_type NOT IN ('family', 'individual') THEN RAISE EXCEPTION 'Choose a valid booking type.'; END IF;
  expected := COALESCE(array_length(p_guest_names, 1), 0);
  IF expected < 1 OR expected > 8 THEN RAISE EXCEPTION 'Add between one and eight guests.'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_guest_names) AS g WHERE g IS NULL OR length(trim(g)) NOT BETWEEN 1 AND 120) THEN RAISE EXCEPTION 'Each guest needs a name of 1–120 characters.'; END IF;
  INSERT INTO public.bookings(owner_id, table_number, booking_type, wheelchair_access)
  VALUES (caller, p_table_number, p_booking_type, COALESCE(p_wheelchair_access, false))
  RETURNING id INTO new_booking_id;
  FOREACH guest_name IN ARRAY p_guest_names LOOP
    INSERT INTO public.booking_seats(booking_id, table_number, seat_number, guest_name)
    VALUES (new_booking_id, p_table_number, seat_no, trim(guest_name));
    seat_no := seat_no + 1;
  END LOOP;
  RETURN new_booking_id;
END;
$$;
GRANT EXECUTE ON FUNCTION public.create_seating_booking(integer, text, text[], boolean) TO authenticated;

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
  SELECT * INTO source_row FROM public.bookings WHERE id = p_source_booking_id AND owner_id = caller AND status = 'confirmed' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Your active booking could not be found.'; END IF;
  SELECT * INTO target_row FROM public.bookings WHERE table_number = p_target_table_number AND status = 'confirmed' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'That table is no longer occupied.'; END IF;
  IF target_row.owner_id = caller THEN RAISE EXCEPTION 'Choose another family’s table.'; END IF;
  SELECT count(*)::integer INTO source_count_value FROM public.booking_seats WHERE booking_id = source_row.id;
  SELECT count(*)::integer INTO target_count_value FROM public.booking_seats WHERE booking_id = target_row.id;
  IF source_count_value = 0 OR target_count_value = 0 OR source_count_value <> target_count_value THEN RAISE EXCEPTION 'Exchange requires equal, non-empty member counts.'; END IF;
  SELECT phone_verified INTO target_verified FROM public.profiles WHERE user_id = target_row.owner_id;
  IF NOT COALESCE(target_verified, false) THEN RAISE EXCEPTION 'The target family has no verified mobile number for WhatsApp.'; END IF;
  IF EXISTS (SELECT 1 FROM public.exchange_requests er WHERE er.status = 'pending' AND er.expires_at > now() AND (er.source_booking_id IN (source_row.id, target_row.id) OR er.target_booking_id IN (source_row.id, target_row.id))) THEN
    RAISE EXCEPTION 'One of these tables already has a pending exchange.';
  END IF;
  INSERT INTO public.exchange_requests(source_booking_id, target_booking_id, requester_id, target_owner_id)
  VALUES (source_row.id, target_row.id, caller, target_row.owner_id)
  RETURNING id INTO new_exchange_id;
  RETURN QUERY SELECT new_exchange_id, (SELECT phone_e164 FROM public.profiles WHERE user_id = target_row.owner_id), source_count_value, target_count_value;
END;
$$;
GRANT EXECUTE ON FUNCTION public.request_table_exchange(uuid, integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.respond_table_exchange(p_exchange_id uuid, p_accept boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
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
  IF request_row.status <> 'pending' OR request_row.expires_at <= now() THEN
    UPDATE public.exchange_requests SET status = 'expired', updated_at = now() WHERE id = p_exchange_id AND status = 'pending';
    RAISE EXCEPTION 'This exchange request has expired.';
  END IF;
  IF NOT p_accept THEN
    UPDATE public.exchange_requests SET status = 'declined', updated_at = now() WHERE id = p_exchange_id;
    RETURN;
  END IF;
  SELECT * INTO source_row FROM public.bookings WHERE id = request_row.source_booking_id AND status = 'confirmed' FOR UPDATE;
  SELECT * INTO target_row FROM public.bookings WHERE id = request_row.target_booking_id AND status = 'confirmed' FOR UPDATE;
  IF source_row.id IS NULL OR target_row.id IS NULL THEN RAISE EXCEPTION 'Both bookings must still be active.'; END IF;
  SELECT count(*)::integer INTO source_count_value FROM public.booking_seats WHERE booking_id = source_row.id;
  SELECT count(*)::integer INTO target_count_value FROM public.booking_seats WHERE booking_id = target_row.id;
  IF source_count_value = 0 OR source_count_value <> target_count_value THEN RAISE EXCEPTION 'The bookings no longer have equal member counts.'; END IF;
  SET CONSTRAINTS booking_seats_table_seat_unique DEFERRED;
  UPDATE public.booking_seats SET table_number = target_row.table_number WHERE booking_id = source_row.id;
  UPDATE public.booking_seats SET table_number = source_row.table_number WHERE booking_id = target_row.id;
  UPDATE public.bookings SET table_number = target_row.table_number, updated_at = now() WHERE id = source_row.id;
  UPDATE public.bookings SET table_number = source_row.table_number, updated_at = now() WHERE id = target_row.id;
  UPDATE public.exchange_requests SET status = 'completed', updated_at = now() WHERE id = p_exchange_id;
  RETURN;
END;
$$;
GRANT EXECUTE ON FUNCTION public.respond_table_exchange(uuid, boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.cancel_seating_booking(p_booking_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Sign in before cancelling a booking.'; END IF;
  UPDATE public.bookings SET status = 'cancelled', updated_at = now()
  WHERE id = p_booking_id AND owner_id = caller AND status = 'confirmed';
  IF NOT FOUND THEN RAISE EXCEPTION 'Your active booking could not be found.'; END IF;
  UPDATE public.exchange_requests SET status = 'cancelled', updated_at = now()
  WHERE status = 'pending' AND (source_booking_id = p_booking_id OR target_booking_id = p_booking_id);
END;
$$;
GRANT EXECUTE ON FUNCTION public.cancel_seating_booking(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_admin_dashboard()
RETURNS TABLE(total_tables integer, total_seats integer, bride_tables integer, bride_capacity integer, groom_tables integer, groom_capacity integer, occupied_tables integer, reserved_seats integer, available_tables integer, available_seats integer, family_bookings integer, individual_bookings integer, wheelchair_tables integer, pending_exchanges integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_seating_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Administrator access is required.'; END IF;
  RETURN QUERY SELECT 50, 400, 25, 200, 25, 200,
    count(*) FILTER (WHERE b.status = 'confirmed')::integer,
    COALESCE(sum(s.seat_count) FILTER (WHERE b.status = 'confirmed'), 0)::integer,
    50 - count(*) FILTER (WHERE b.status = 'confirmed')::integer,
    400 - COALESCE(sum(s.seat_count) FILTER (WHERE b.status = 'confirmed'), 0)::integer,
    count(*) FILTER (WHERE b.status = 'confirmed' AND b.booking_type = 'family')::integer,
    count(*) FILTER (WHERE b.status = 'confirmed' AND b.booking_type = 'individual')::integer,
    count(*) FILTER (WHERE b.status = 'confirmed' AND b.wheelchair_access)::integer,
    (SELECT count(*)::integer FROM public.exchange_requests er WHERE er.status = 'pending' AND er.expires_at > now())
  FROM public.bookings b
  LEFT JOIN LATERAL (SELECT count(*)::integer AS seat_count FROM public.booking_seats bs WHERE bs.booking_id = b.id) s ON true;
END;
$$;
GRANT EXECUTE ON FUNCTION public.get_admin_dashboard() TO authenticated;

CREATE OR REPLACE FUNCTION public.get_admin_bookings()
RETURNS TABLE(booking_id uuid, table_number smallint, side text, booking_type text, owner_id uuid, member_count integer, wheelchair_access boolean, status text, created_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_seating_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Administrator access is required.'; END IF;
  RETURN QUERY SELECT b.id, b.table_number, CASE WHEN b.table_number <= 25 THEN 'bride' ELSE 'groom' END,
    b.booking_type, b.owner_id, count(bs.id)::integer, b.wheelchair_access, b.status, b.created_at
  FROM public.bookings b LEFT JOIN public.booking_seats bs ON bs.booking_id = b.id
  GROUP BY b.id ORDER BY b.table_number;
END;
$$;
GRANT EXECUTE ON FUNCTION public.get_admin_bookings() TO authenticated;

CREATE OR REPLACE FUNCTION public.get_my_exchanges()
RETURNS TABLE(exchange_id uuid, source_table smallint, target_table smallint, requester_id uuid, target_owner_id uuid, status text, expires_at timestamptz, created_at timestamptz, is_incoming boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in before viewing exchanges.'; END IF;
  RETURN QUERY SELECT er.id, sb.table_number, tb.table_number, er.requester_id, er.target_owner_id,
    CASE WHEN er.status = 'pending' AND er.expires_at <= now() THEN 'expired' ELSE er.status END,
    er.expires_at, er.created_at, er.target_owner_id = auth.uid()
  FROM public.exchange_requests er
  JOIN public.bookings sb ON sb.id = er.source_booking_id
  JOIN public.bookings tb ON tb.id = er.target_booking_id
  WHERE er.requester_id = auth.uid() OR er.target_owner_id = auth.uid() OR public.has_seating_role(auth.uid(), 'admin')
  ORDER BY er.created_at DESC;
END;
$$;
GRANT EXECUTE ON FUNCTION public.get_my_exchanges() TO authenticated;

CREATE OR REPLACE FUNCTION public.get_admin_exchanges()
RETURNS TABLE(exchange_id uuid, source_table smallint, target_table smallint, requester_id uuid, target_owner_id uuid, status text, expires_at timestamptz, created_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_seating_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Administrator access is required.'; END IF;
  RETURN QUERY SELECT er.id, sb.table_number, tb.table_number, er.requester_id, er.target_owner_id,
    CASE WHEN er.status = 'pending' AND er.expires_at <= now() THEN 'expired' ELSE er.status END,
    er.expires_at, er.created_at
  FROM public.exchange_requests er
  JOIN public.bookings sb ON sb.id = er.source_booking_id
  JOIN public.bookings tb ON tb.id = er.target_booking_id
  ORDER BY er.created_at DESC;
END;
$$;
GRANT EXECUTE ON FUNCTION public.get_admin_exchanges() TO authenticated;
