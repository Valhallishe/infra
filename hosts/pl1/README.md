# PL1 Valhallishe mesh

PL1 (`79.98.38.26`) remains Ubuntu. Its mesh units and scripts are generated
from the shared topology by `nix build path:.#pl1-mesh`; run
`bash scripts/deploy-pl1-mesh.sh` from the repository to build, copy the
closure and activate it. The switch
updates the peer units from the inventory. Host-private keys are age-encrypted
and decrypted using PL1's SSH host key only when configuring the interfaces.

PL1 exports `10.1.0.4/32` and its `10.1.4.0/24` service subnet. It forwards
traffic between authenticated mesh interfaces. Existing public internet routes
are not changed.
