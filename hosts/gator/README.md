# Gator

Gator (`135.126.45.92`) runs the Russia Remnanode, reverse proxy and
subscription cache. The Remnawave panel is on Archserver; Gator reaches it
through the Valhallishe mesh and the relay on Halo. TCP port 6085 relays SSH
to Archserver by the same path.

`infra0` supplies Gator's Valhallishe addresses. Separate point-to-point
AmneziaWG links connect it to every `client-server` node, and Babel exchanges
routes over those links. Archserver is a `client-only` node attached to Halo.
The old sixty9 AWG is retired; it is not needed for node management, the
panel, subscription cache or SSH relay.

The runtime data under `/srv` contains the restored Compose projects, proxy
configuration, certificate lineage, cache, warmer state and node credentials.
The subscription cache's deny-list directory must remain searchable by its
nginx worker so revoked subscriptions are rejected even when cached.

The Russia profile exposes `RU_XHTTP_PL_DIRECT` and `RU_HY2_PL_DIRECT`.
