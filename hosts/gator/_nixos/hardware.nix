{
  boot.loader.grub = {
    enable = true;
    configurationLimit = 5;
  };
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_blk"
  ];
  boot.kernelParams = [
    "console=tty1"
    "console=ttyS0"
  ];
  services.qemuGuest.enable = true;
}
