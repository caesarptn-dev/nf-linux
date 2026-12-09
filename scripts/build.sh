#!/bin/bash
# Builds: mainline Linux + Exynos8890 (S7) patches + gracerlte DTS + uniLoader -> BOOT image
set -x
ROOT=$PWD; OUT=$ROOT/out; mkdir -p $OUT; W=$ROOT/work; mkdir -p $W; cd $W
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
git clone --filter=blob:none --no-checkout https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git linux || exit 1
(cd linux && git checkout -q v6.18-rc1) || exit 1
git clone --depth 1 https://github.com/ivoszbg/uniLoader || exit 1
cd linux
git config user.email a@b.c; git config user.name ci
# Exynos8890 pieces still on the mailing list (best effort; skipped ones logged)
G=ivo.ivanov.ivanov1@gmail.com
for id in 20250914112942.2604194-2-$G 20250914114457.2610013-2-$G 20250914122116.2616801-2-$G 20250914124227.2619925-2-$G \
          20250914131452.2622609-1-$G 20250914131620.2622667-1-$G 20250914131848.2622817-1-$G 20250914132033.2622886-1-$G \
          20250914132201.2622955-1-$G 20250914132339.2623006-1-$G 20250914134458.2624176-2-$G 20250914135652.2626066-1-$G \
          20250914145555.2631595-2-$G 20251017161334.1295955-1-$G 20250914150321.2632019-1-$G; do
  echo "### $id" >> $OUT/am.log
  b4 am -o $W/p -s $id >> $OUT/b4.log 2>&1
  for m in $W/p/*.mbx; do [ -f "$m" ] || continue; git am -3 "$m" >> $OUT/am.log 2>&1 && echo "APPLIED $id" >> $OUT/am.log || { echo "FAILED $id" >> $OUT/am.log; git am --abort; }; done
  rm -rf $W/p
done
ls arch/arm64/boot/dts/exynos/ | grep 8890 > $OUT/dts_present.log
# Note FE DTS: derived from herolte (same SoC, same 1440x2560 panel size)
D=arch/arm64/boot/dts/exynos
if [ -f $D/exynos8890-herolte.dts ]; then
  sed -e 's/herolte/gracerlte/g; s/Galaxy S7/Galaxy Note FE/g' $D/exynos8890-herolte.dts > $D/exynos8890-gracerlte.dts
  grep -q gracerlte $D/Makefile || echo 'dtb-$(CONFIG_ARCH_EXYNOS) += exynos8890-gracerlte.dtb' >> $D/Makefile
fi
make defconfig
scripts/config -e ARCH_EXYNOS -e SERIAL_SAMSUNG -e PSTORE -e PSTORE_RAM -e PSTORE_CONSOLE -e FB_SIMPLE -e SYSFB_SIMPLEFB \
  -e DRM_SIMPLEDRM -e FRAMEBUFFER_CONSOLE -e EARLY_PRINTK -e SCSI_UFSHCD -e SCSI_UFS_EXYNOS -e CLK_EXYNOS8890 -e BLK_DEV_INITRD
make olddefconfig
make -j$(nproc) Image dtbs > $OUT/kernel.log 2>&1 ; echo KBUILD=$? >> $OUT/kernel.log
cp arch/arm64/boot/Image $W/ 2>/dev/null; cp $D/exynos8890-gracerlte.dtb $OUT/ 2>/dev/null
# uniLoader: gracerlte board derived from herolte, FB at 0xD8000000 (LK framebuffer on N935F)
cd $W/uniLoader
sed -e 's/herolte/gracerlte/g; s/HEROLTE/GRACERLTE/g; s/0xe2a00000/0xd8000000/' board/samsung/board-herolte.c > board/samsung/board-gracerlte.c
echo "obj-\$(CONFIG_SAMSUNG_GRACERLTE) += board-gracerlte.o" >> board/samsung/Makefile
python3 - <<'PY'
import re
p='board/Kconfig'; s=open(p).read()
m=re.search(r'\tconfig SAMSUNG_HEROLTE\n(?:\t\t.*\n)+',s)
blk=m.group(0).replace('HEROLTE','GRACERLTE').replace('herolte','gracerlte')
s=s.replace(m.group(0),m.group(0)+blk); open(p,'w').write(s)
PY
sed 's/HEROLTE/GRACERLTE/' configs/herolte_defconfig > configs/gracerlte_defconfig
cp $W/Image blob/Image; [ -f $OUT/exynos8890-gracerlte.dtb ] && cp $OUT/exynos8890-gracerlte.dtb blob/dtb || { echo NODTB > $OUT/uni.log; exit 0; }
mkdir -p $W/rd/{proc,sys,dev,bin,sys/fs/pstore}; cp /usr/bin/busybox $W/rd/bin/busybox
cat > $W/rd/init <<'INIT'
#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc p /proc; mount -t sysfs s /sys; mount -t devtmpfs d /dev
mount -t pstore pstore /sys/fs/pstore
echo "ztOS note fe: kernel alive" > /dev/kmsg
while true; do dmesg | tail -40 > /dev/console; sleep 5; done
INIT
chmod +x $W/rd/init; (cd $W/rd && find . | cpio -o -H newc > $W/uniLoader/blob/ramdisk)
make ARCH=aarch64 CROSS_COMPILE=aarch64-linux-gnu- gracerlte_defconfig > $OUT/uni.log 2>&1
make ARCH=aarch64 CROSS_COMPILE=aarch64-linux-gnu- -j4 >> $OUT/uni.log 2>&1 ; echo UNI=$? >> $OUT/uni.log
ls -R . | grep -iE "uniLoader$|\.bin$|\.elf$" >> $OUT/uni.log
cp uniLoader* $OUT/ 2>/dev/null
# BOOT image: uniLoader as "kernel", Samsung tail marker
BIN=$(ls uniLoader.bin uniLoader 2>/dev/null | head -1)
[ -n "$BIN" ] && python3 $ROOT/scripts/mkboot.py $BIN $OUT/n935f-mainline-boot.img \
  && printf 'SEANDROIDENFORCE' >> $OUT/n935f-mainline-boot.img
ls -l $OUT
