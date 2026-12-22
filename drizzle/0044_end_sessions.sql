-- Sign everyone out, once.
--
-- Until f64838e the session cookie rode on responses a caching proxy could keep
-- and replay to someone else. That commit stopped the leak and ended no session,
-- so a cookie that got out before it still signed in, and renewed itself each
-- time it was used. Which sessions leaked can't be told apart, so all of them
-- end here. Everyone signs in again the next time they open the app.
DELETE FROM "session";
