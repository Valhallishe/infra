{
  infra.nodes.gator = {
    hostId = 3;
    mesh.role = "client-server";
    awg.endpoint = "135.126.45.92:51825";
  };
  infra.hosts.gator.services.awg.peer = "halo";
}
