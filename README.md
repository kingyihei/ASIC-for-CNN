# ASIC-for-CNN

This is a ASIC for hand-written digits recognition and the task is from IC2 course in 2026UESTC.

2026.12.5

MODE1 : 54+1 multiplier , 392.3 claps , 66.67MHz 38.2m um2      100MHz 39m um2      125MHz 39.7m um2

MODE2 : 54+2 multiplier , 527.2 claps , 7ns , 37.4m um2

2026.12.8

MODE1 : 54+1 multiplier , 392.3 claps , 66.67MHz 37.8m um2   83.33MHz 37.57m um2   100MHz 37.92m um2   111.11MHz 38.29m un2   125MHz 39.0m um2

2026.12.9

setup/hold 0.6/0.36

MODE1 : 54+1 multiplier , 392.3 claps ,  83.33MHz 37.54m um2   100MHz 37.99m um2   111.11MHz 38.38m um2   125MHz 39.52m um2  133.33MHz 40.46m um2  142.86MHz 41.9m um2    153.85MHz 45.64m um2   166.67MHz  50.28m um2

2026.12.10

signoff 100MHz 133.33MHz 142.86MHz 153,85MHz 392,125 FPS

We need to check if everything is right.First, check claps remains 393(near).Second, check scripts of icc is correct while teacher didn't give us examples.

AI says the approximate breakdown may be 6.2ns which means nearly 420000 FPS

2026.12.11

Signoff 6.35ns with setup/hold 0.25/0.36(not 0.6/0.36) which means 400,000FPS

Next week:core area 740 or 760 ; IR drop percentage in SMIC180
