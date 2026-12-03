-- Atomic "check, then decrement" for a seat counter.
-- Redis runs the whole script as one step, so no other client can change the
-- counter between the check and the DECR.
--
-- KEYS[1]  counter key, for example availability:LAB06:TRIP-M2-20260429-0800
--
-- Returns the new count after taking one seat, or -1 when no seat is left.
-- A missing key is an error, not zero: Redis has no value for the trip, so the
-- caller must read the real number from PostgreSQL instead of guessing.
local current = redis.call('GET', KEYS[1])

if current == false then
  return redis.error_reply('availability unknown')
end

if tonumber(current) <= 0 then
  return -1
end

return redis.call('DECR', KEYS[1])
