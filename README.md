# middleware-rate-limit

`rate-limit-handler`, the rate-limit mixin of [middleware-protocol](https://github.com/egao1980/middleware-protocol): token buckets per key, counters on [cache-protocol](https://github.com/egao1980/cache-protocol), limits and refusals decided on [policy-protocol](https://github.com/egao1980/policy-protocol), 429 with `Retry-After`.

- `:rate-limit '(100 60)`: 100 requests per 60 s for each key, in bursts of up to 100, one token back every 0.6 s (GCRA, the token bucket kept as one number).
- `:rate-limit-key`: a function of the request giving the key. Default `client-address` (the `:client-address` request property a proxy layer sets, else the peer address).
- `:rate-limit-store`: any cache-protocol backend. In-memory by default; give several app instances one Redis store ([cache-backend-redis](https://github.com/egao1980/cache-backend-redis)) and they share the buckets. Updates go through `cache-cas`, so concurrent requests never over-admit, and every write has a TTL.
- `:rate-limit-policy`: an inner policy layer. Its permits on action `"limit"` add limits through `(limit N SECONDS)` obligations, and its forbids refuse. Context facts: `(method m)`, `(client a)`, `(key k)`, `(route r)`, `(user u)`. For limits that differ per caller (looser for some), leave `:rate-limit` NIL and give every limit in the layer. `check-rate-limit` and `explain-rate-limit` say why a request was refused.
- Refused: `429 Too Many Requests` with `Retry-After`; allowed: the response gets `RateLimit-Limit`, `RateLimit-Remaining`, `RateLimit-Reset` and `RateLimit-Policy` (IETF draft 06 fields; `:rate-limit-headers nil` turns them off). A refusal signals `rate-limited` for logging.
- Package `middleware-rate-limit`, nickname `stack-middleware-rate-limit`. The file header of `src/rate-limit.lisp` is the specification. Clack requests only (needs [middleware-backend-clack](https://github.com/egao1980/middleware-backend-clack)); others pass through.

```lisp
(asdf:load-system "middleware-rate-limit")

(stack-policy:defpolicy extra-limits ()
  (permit :id "login" :action "limit" :resource "/login" :obligation (limit 5 60))
  (permit :id "bots" :action "limit" :when (user "crawler") :obligation (limit 10 3600))
  (forbid :id "blocked" :action "request" :when (client "203.0.113.9")))

(stack-middleware-clack:clack-app
 (stack-middleware:make-handler '(stack-middleware-rate-limit:rate-limit-handler
                                  stack-middleware-clack:clack-handler)
                                :app #'my-clack-app
                                :rate-limit '(100 60)          ; everyone
                                :rate-limit-policy 'extra-limits)) ; plus these
```

```sh
cl-repo test --system middleware-rate-limit
```

## Changes

- 0.1.1: a burst admits all N when SECONDS/N is not a whole number of µs (#2). The stored TAT is now in 1/N µs ticks: upgrade instances that share a store together.
- 0.1.0: `rate-limit-handler` ([middleware-protocol#5](https://github.com/egao1980/middleware-protocol/issues/5)).

## License

MIT, see [LICENSE](LICENSE).
