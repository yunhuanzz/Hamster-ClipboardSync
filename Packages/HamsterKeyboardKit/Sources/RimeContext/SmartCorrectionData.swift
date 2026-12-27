//
//  SmartCorrectionData.swift
//  HamsterKeyboardKit
//
//  智能纠错数据表 (2026-12-27, 去容错开关改智能纠错):
//  由 cn_dicts/base.dict.yaml 机械生成, 与评测集无人工
//  挑选关系 (教考分离: 表按权重阈值全量生成, 不按
//  评测句增删; 评测 intended 与 base 词条天然重叠率
//  在交付报告披露)。
//  - syllableCodeLogProb: 音节 unigram 频率按九键码桶
//    聚合 (218 桶) 的 log 概率, 变体 DP 排序用。
//  - phraseTable: base 中 >=3 字、权重 >=10000 的条目
//    (6091 条, 权重降序), 简拼 (声母码) 常用句保底用;
//    每行 "词\t音节 音节 ..."。
//  重新生成: tests/smart-correction/impl/gen_data.py
//  (harness 侧脚本, 输入 base.dict.yaml)。
//

import Foundation

enum SmartCorrectionData {
  static let syllableCodeLogProbText =
    "2:-6.0445 22:-5.3560 224:-5.4680 226:-4.7914 2264:-6.6472 23:-7.1616 234:-5.7289 236:-6.3333 2364:-7"
    + ".5277 24:-4.8733 242:-6.4867 2424:-8.8954 2426:-5.0565 24264:-5.6398 243:-5.8029 2436:-7.7600 24364:"
    + "-5.4750 244:-5.9005 246:-8.7326 2464:-6.4492 24664:-6.9378 2468:-7.7496 248:-5.2602 2482:-13.7016 24"
    + "824:-11.7516 24826:-6.6628 248264:-7.2093 2484:-8.9153 2486:-7.5934 26:-5.6359 264:-10.2228 2664:-6."
    + "8288 268:-10.2955 28:-3.9342 2826:-11.3259 284:-8.7218 286:-6.4695 3:-7.3560 32:-4.3817 324:-5.9516 "
    + "326:-4.2191 3264:-5.1151 33:-3.8791 334:-5.8911 336:-5.9798 3364:-5.8217 34:-5.2419 342:-13.1311 342"
    + "6:-5.1762 343:-8.7429 3464:-5.9887 348:-9.0024 36:-7.3509 3664:-5.6940 368:-5.4035 37:-5.4532 38:-4."
    + "8690 3826:-6.7925 384:-5.7323 386:-5.6077 42:-4.9482 424:-4.7911 426:-4.2170 4264:-6.4105 43:-4.2528"
    + " 434:-5.8807 436:-5.4475 4364:-6.6991 4664:-5.1730 468:-5.2812 48:-5.5099 482:-5.3635 4824:-7.0403 4"
    + "826:-5.1055 48264:-6.3008 484:-4.6161 486:-4.5242 52:-6.4402 524:-4.7023 526:-4.8227 5264:-7.2517 53"
    + ":-3.8235 534:-6.9138 536:-7.9038 5364:-7.7617 54:-3.7823 542:-5.0518 5426:-4.2289 54264:-5.2439 543:"
    + "-5.0700 546:-5.1584 5464:-4.9479 54664:-11.7659 548:-4.6120 56:-11.7457 5664:-6.4912 568:-6.5534 58:"
    + "-4.9501 582:-8.7240 5824:-6.3403 5826:-7.0157 58264:-7.4380 583:-5.9541 584:-8.6030 586:-5.7786 6:-8"
    + ".3031 62:-4.5568 624:-6.3206 626:-5.4008 6264:-7.8538 63:-5.0119 634:-4.7307 636:-4.8162 6364:-5.395"
    + "2 64:-3.9994 6426:-5.2288 64264:-8.4804 643:-8.9475 646:-6.2168 6464:-5.6084 648:-7.8051 66:-6.4244 "
    + "6664:-7.4199 668:-8.0464 68:-5.6055 6826:-8.9138 683:-10.3183 686:-8.7810 72:-7.1173 724:-6.4470 726"
    + ":-5.2312 7264:-6.1989 73:-6.5833 734:-7.0725 736:-4.5830 7364:-6.9465 74:-4.2426 742:-6.5783 7424:-9"
    + ".5127 7426:-4.8220 74264:-4.9269 743:-5.8656 7434:-7.7556 7436:-5.1831 74364:-5.3059 744:-3.2759 746"
    + ":-6.0447 7464:-5.2051 74664:-9.3523 7468:-5.3592 748:-5.2242 7482:-8.7436 74824:-8.0931 74826:-11.21"
    + "41 748264:-7.9134 7484:-5.9762 7486:-5.3751 76:-7.3905 7664:-6.4121 768:-7.4082 78:-4.5433 7826:-5.5"
    + "033 783:-6.8730 784:-6.9691 786:-5.6444 82:-4.8189 824:-5.9358 826:-6.3112 8264:-7.3768 83:-6.9324 8"
    + "34:-11.0590 8364:-8.4321 84:-5.7567 8426:-5.1415 843:-7.6475 8464:-6.2582 8664:-5.6389 868:-6.1954 8"
    + "8:-6.4326 8826:-7.8635 884:-7.1716 886:-7.2057 92:-6.0990 924:-4.4709 926:-4.1297 9264:-5.0707 93:-4"
    + ".7471 934:-4.7207 936:-5.3506 9364:-7.8051 94:-3.2332 942:-5.3911 9424:-8.2560 9426:-4.1239 94264:-4"
    + ".5465 943:-4.1164 9436:-5.8332 94364:-5.5372 944:-4.2686 946:-4.7231 9464:-4.6581 94664:-5.0425 9468"
    + ":-6.6062 948:-5.2689 9482:-8.3552 94824:-12.0666 94826:-6.4453 948264:-6.7764 9484:-8.2426 9486:-6.9"
    + "257 96:-3.6911 9664:-5.4265 968:-4.1007 98:-4.2051 9826:-5.2100 983:-5.2486 984:-6.1702 986:-5.0508"

  static let phraseTableText = """
哈哈哈	ha ha ha
的时候	de shi hou
我觉得	wo jue de
为什么	wei shen me
江泽民	jiang ze min
三国群英传	san guo qun ying zhuan
江泽民同志	jiang ze min tong zhi
哈哈哈哈	ha ha ha ha
是不是	shi bu shi
我知道	wo zhi dao
我现在	wo xian zai
你知道	ni zhi dao
你可以	ni ke yi
我也是	wo ye shi
在这里	zai zhe li
我已经	wo yi jing
不知道	bu zhi dao
房地产	fang di chan
亲爱的	qin ai de
告诉我	gao su wo
我不知道	wo bu zhi dao
因为我	yin wei wo
我们要	wo men yao
我可以	wo ke yi
所以我	suo yi wo
哈哈哈哈哈	ha ha ha ha ha
我只是	wo zhi shi
他们的	ta men de
一个人	yi ge ren
你现在	ni xian zai
对不起	dui bu qi
你怎么	ni zen me
有没有	you mei you
我没有	wo mei you
哈哈哈哈哈哈哈	ha ha ha ha ha ha ha
我喜欢	wo xi huan
是什么	shi shen me
你不是	ni bu shi
谢谢你	xie xie ni
让我们	rang wo men
自己的	zi ji de
怎么样	zen me yang
看起来	kan qi lai
我不是	wo bu shi
可能是	ke neng shi
怎么办	zen me ban
是因为	shi yin wei
你觉得	ni jue de
应该是	ying gai shi
什么时候	shen me shi hou
我们就	wo men jiu
就好了	jiu hao le
你应该	ni ying gai
都没有	dou mei you
有什么	you shen me
我们是	wo men shi
这就是	zhe jiu shi
我就是	wo jiu shi
哈哈哈哈哈哈	ha ha ha ha ha ha
生日快乐	sheng ri kuai le
怎么了	zen me le
我们可以	wo men ke yi
大家都	da jia dou
在哪里	zai na li
真的是	zhen de shi
我还是	wo hai shi
我以为	wo yi wei
告诉你	gao su ni
我不会	wo bu hui
我们不	wo men bu
你这个	ni zhe ge
在一起	zai yi qi
我自己	wo zi ji
是一个	shi yi ge
我一直	wo yi zhi
就可以	jiu ke yi
有一个	you yi ge
因为你	yin wei ni
我不想	wo bu xiang
的地方	de di fang
这不是	zhe bu shi
有时候	you shi hou
一定要	yi ding yao
你为什么	ni wei shen me
你自己	ni zi ji
这件事	zhe jian shi
你是不是	ni shi bu shi
我们会	wo men hui
这样的	zhe yang de
什么的	shen me de
不好意思	bu hao yi si
我不能	wo bu neng
还没有	hai mei you
我是说	wo shi shuo
我认为	wo ren wei
第一次	di yi ci
要不要	yao bu yao
我也想	wo ye xiang
看到了	kan dao le
为什么要	wei shen me yao
这么多	zhe me duo
回来了	hui lai le
你已经	ni yi jing
也没有	ye mei you
五个亿	wu ge yi
能不能	neng bu neng
这是我	zhe shi wo
我给你	wo gei ni
可能会	ke neng hui
差不多	cha bu duo
我们有	wo men you
还可以	hai ke yi
没关系	mei guan xi
也可以	ye ke yi
我们也	wo men ye
会不会	hui bu hui
不喜欢	bu xi huan
在那里	zai na li
让他们	rang ta men
到时候	dao shi hou
这么做	zhe me zuo
不需要	bu xu yao
没什么	mei shen me
我们得	wo men dei
看到你	kan dao ni
有很多	you hen duo
你还是	ni hai shi
主要是	zhu yao shi
我感觉	wo gan jue
男朋友	nan peng you
那么多	na me duo
这么说	zhe me shuo
我希望	wo xi wang
那就是	na jiu shi
不可能	bu ke neng
新年快乐	xin nian kuai le
现在是	xian zai shi
任何人	ren he ren
给我们	gei wo men
第一个	di yi ge
打电话	da dian hua
他们是	ta men shi
一个月	yi ge yue
不是吗	bu shi ma
上市公司	shang shi gong si
好不好	hao bu hao
都可以	dou ke yi
我知道你	wo zhi dao ni
是真的	shi zhen de
来这里	lai zhe li
怎么会	zen me hui
我怎么	wo zen me
有机会	you ji hui
我要去	wo yao qu
就这样	jiu zhe yang
没办法	mei ban fa
你也是	ni ye shi
他妈的	ta ma de
你不会	ni bu hui
孩子们	hai zi men
并没有	bing mei you
你喜欢	ni xi huan
你没有	ni mei you
不是我	bu shi wo
而不是	er bu shi
其他人	qi ta ren
因为他	yin wei ta
一直在	yi zhi zai
啥时候	sha shi hou
就行了	jiu xing le
另一个	ling yi ge
做什么	zuo shen me
太好了	tai hao le
没想到	mei xiang dao
办公室	ban gong shi
这句话	zhe ju hua
不一样	bu yi yang
女朋友	nv peng you
一定是	yi ding shi
越来越	yue lai yue
你就是	ni jiu shi
到现在	dao xian zai
很多人	hen duo ren
你必须	ni bi xu
我应该	wo ying gai
可是我	ke shi wo
这样做	zhe yang zuo
这是一个	zhe shi yi ge
我也要	wo ye yao
你以为	ni yi wei
也不会	ye bu hui
那个人	na ge ren
我们必须	wo men bi xu
我看到	wo kan dao
每个人	mei ge ren
为什么不	wei shen me bu
并不是	bing bu shi
没有人	mei you ren
太多了	tai duo le
这一点	zhe yi dian
一定会	yi ding hui
没问题	mei wen ti
什么是	shen me shi
你说的	ni shuo de
他们都	ta men dou
找到了	zhao dao le
我也觉得	wo ye jue de
肯定是	ken ding shi
知道了	zhi dao le
你需要	ni xu yao
么么哒	me me da
我还没	wo hai mei
在这儿	zai zhe er
你知道吗	ni zhi dao ma
我以前	wo yi qian
真的很	zhen de hen
这几天	zhe ji tian
我记得	wo ji de
出来了	chu lai le
这里是	zhe li shi
在这个	zai zhe ge
等一下	deng yi xia
一起去	yi qi qu
那时候	na shi hou
事实上	shi shi shang
睡不着	shui bu zhao
还是要	hai shi yao
我们应该	wo men ying gai
你认为	ni ren wei
一切都	yi qie dou
有时间	you shi jian
挺好的	ting hao de
好像是	hao xiang shi
干什么	gan shen me
我相信	wo xiang xin
就不会	jiu bu hui
我爱你	wo ai ni
告诉他	gao su ta
一会儿	yi hui er
年轻人	nian qing ren
发现了	fa xian le
我明天	wo ming tian
有关部门	you guan bu men
相信我	xiang xin wo
找不到	zhao bu dao
别担心	bie dan xin
啊啊啊	a a a
其他的	qi ta de
回家了	hui jia le
这一切	zhe yi qie
这个问题	zhe ge wen ti
这个人	zhe ge ren
知道你	zhi dao ni
你居然	ni ju ran
你这样	ni zhe yang
就是这样	jiu shi zhe yang
得到了	de dao le
两个人	liang ge ren
把自己	ba zi ji
说不定	shuo bu ding
小时候	xiao shi hou
实际上	shi ji shang
你是个	ni shi ge
我们一起	wo men yi qi
什么事	shen me shi
说实话	shuo shi hua
就是你	jiu shi ni
我的意思是	wo de yi si shi
这种事	zhe zhong shi
我想要	wo xiang yao
是他们	shi ta men
我还以为	wo hai yi wei
我昨天	wo zuo tian
我是个	wo shi ge
这是你	zhe shi ni
你不要	ni bu yao
听起来	ting qi lai
我们将	wo men jiang
发生了	fa sheng le
不开心	bu kai xin
但是你	dan shi ni
就这么	jiu zhe me
就知道	jiu zhi dao
说什么	shuo shen me
喜欢你	xi huan ni
结束了	jie shu le
在学校	zai xue xiao
是一种	shi yi zhong
那不是	na bu shi
就是我	jiu shi wo
什么都	shen me dou
就开始	jiu kai shi
你给我	ni gei wo
好久没	hao jiu mei
这是个	zhe shi ge
是为了	shi wei le
他们说	ta men shuo
我们家	wo men jia
就没有	jiu mei you
我也不知道	wo ye bu zhi dao
接下来	jie xia lai
第二天	di er tian
董事长	dong shi zhang
准备好	zhun bei hao
问题是	wen ti shi
想知道	xiang zhi dao
特别是	te bie shi
有可能	you ke neng
我发现	wo fa xian
对我来说	dui wo lai shuo
出现了	chu xian le
有些人	you xie ren
又不是	you bu shi
我帮你	wo bang ni
我当时	wo dang shi
一辈子	yi bei zi
也就是	ye jiu shi
二手车	er shou che
基本上	ji ben shang
更好的	geng hao de
这是我的	zhe shi wo de
跟我说	gen wo shuo
本来就	ben lai jiu
不是你	bu shi ni
回去了	hui qu le
知道吗	zhi dao ma
也不能	ye bu neng
现在就	xian zai jiu
在哪儿	zai na er
是这样的	shi zhe yang de
过去了	guo qu le
就可以了	jiu ke yi le
你不知道	ni bu zhi dao
没有什么	mei you shen me
女孩子	nv hai zi
起来了	qi lai le
巧克力	qiao ke li
你们俩	ni men lia
其实是	qi shi shi
很喜欢	hen xi huan
听我说	ting wo shuo
每一个	mei yi ge
看上去	kan shang qu
必须的	bi xu de
当然是	dang ran shi
今天是	jin tian shi
所有人	suo you ren
别这样	bie zhe yang
我不喜欢	wo bu xi huan
这些人	zhe xie ren
如果有	ru guo you
对不对	dui bu dui
早上好	zao shang hao
给自己	gei zi ji
来找我	lai zhao wo
告诉我们	gao su wo men
还是很	hai shi hen
他是个	ta shi ge
这两天	zhe liang tian
然后就	ran hou jiu
回来的	hui lai de
其实我	qi shi wo
已经被	yi jing bei
我想我	wo xiang wo
很开心	hen kai xin
结婚了	jie hun le
发生的	fa sheng de
还不错	hai bu cuo
离开了	li kai le
每次都	mei ci dou
来来来	lai lai lai
你一定	ni yi ding
让自己	rang zi ji
比较好	bi jiao hao
不可以	bu ke yi
肯定会	ken ding hui
一点点	yi dian dian
给他们	gei ta men
为什么你	wei shen me ni
跟我们	gen wo men
你们两个	ni men liang ge
没有啊	mei you a
很高兴	hen gao xing
跟你说	gen ni shuo
一开始	yi kai shi
不是说	bu shi shuo
都不知道	dou bu zhi dao
前几天	qian ji tian
多少钱	duo shao qian
小朋友	xiao peng you
没有了	mei you le
图书馆	tu shu guan
正确的	zheng que de
都不会	dou bu hui
很抱歉	hen bao qian
唯一的	wei yi de
怎么可能	zen me ke neng
这也是	zhe ye shi
世界上	shi jie shang
这里有	zhe li you
辛苦了	xin ku le
大部分	da bu fen
什么样的	shen me yang de
我刚刚	wo gang gang
我的天	wo de tian
什么呢	shen me ne
可以说	ke yi shuo
小仙女	xiao xian nv
很容易	hen rong yi
俱乐部	ju le bu
这是什么	zhe shi shen me
出来的	chu lai de
就不能	jiu bu neng
是我们	shi wo men
不得不	bu de bu
开始了	kai shi le
现在都	xian zai dou
那我们	na wo men
但我们	dan wo men
可以的	ke yi de
实验室	shi yan shi
变成了	bian cheng le
太棒了	tai bang le
很重要	hen zhong yao
重要的	zhong yao de
怎么能	zen me neng
真的吗	zhen de ma
不同的	bu tong de
我想你	wo xiang ni
我朋友	wo peng you
失去了	shi qu le
真正的	zhen zheng de
在北京	zai bei jing
我就不	wo jiu bu
你有没有	ni you mei you
这家伙	zhe jia huo
意大利	yi da li
你最好	ni zui hao
下一个	xia yi ge
也许是	ye xu shi
一直都	yi zhi dou
我告诉你	wo gao su ni
那我就	na wo jiu
幸福的	xing fu de
把这个	ba zhe ge
你知道的	ni zhi dao de
可以吗	ke yi ma
意味着	yi wei zhe
有一天	you yi tian
是什么意思	shi shen me yi si
不应该	bu ying gai
原来是	yuan lai shi
我只想	wo zhi xiang
看不到	kan bu dao
成功的	cheng gong de
你到底	ni dao di
怎么回事	zen me hui shi
那家伙	na jia huo
的时间	de shi jian
可以去	ke yi qu
说出来	shuo chu lai
我妈妈	wo ma ma
工作了	gong zuo le
认识的	ren shi de
没看到	mei kan dao
吃东西	chi dong xi
在里面	zai li mian
一句话	yi ju hua
我还有	wo hai you
全世界	quan shi jie
我每天	wo mei tian
给你们	gei ni men
巨大的	ju da de
的意思	de yi si
电视剧	dian shi ju
这么好	zhe me hao
我想知道	wo xiang zhi dao
我的朋友	wo de peng you
如果不	ru guo bu
不容易	bu rong yi
我还在	wo hai zai
我是不是	wo shi bu shi
我一个	wo yi ge
这个世界	zhe ge shi jie
看到我	kan dao wo
你怎么知道	ni zen me zhi dao
还有一个	hai you yi ge
这样说	zhe yang shuo
就是要	jiu shi yao
摩托车	mo tuo che
厉害了	li hai le
不能再	bu neng zai
尤其是	you qi shi
这个是	zhe ge shi
明明是	ming ming shi
今天的	jin tian de
告诉她	gao su ta
只不过	zhi bu guo
怎么说	zen me shuo
我也不	wo ye bu
还不是	hai bu shi
作为一个	zuo wei yi ge
你想要	ni xiang yao
受不了	shou bu liao
有问题	you wen ti
所以说	suo yi shuo
好喜欢	hao xi huan
关键是	guan jian shi
从来没有	cong lai mei you
可以用	ke yi yong
这么久	zhe me jiu
只要你	zhi yao ni
小哥哥	xiao ge ge
出现在	chu xian zai
我很抱歉	wo hen bao qian
还是有	hai shi you
演唱会	yan chang hui
有一种	you yi zhong
真是的	zhen shi de
好久不见	hao jiu bu jian
已经是	yi jing shi
好可爱	hao ke ai
不要再	bu yao zai
大多数	da duo shu
幼儿园	you er yuan
也不知道	ye bu zhi dao
我儿子	wo er zi
一部分	yi bu fen
也就是说	ye jiu shi shuo
确实是	que shi shi
你要是	ni yao shi
在这里的	zai zhe li de
实在是	shi zai shi
我们知道	wo men zhi dao
还需要	hai xu yao
俄罗斯	e luo si
已经在	yi jing zai
晚上好	wan shang hao
剩下的	sheng xia de
我这里	wo zhe li
什么东西	shen me dong xi
全国人大常委会	quan guo ren da chang wei hui
过几天	guo ji tian
也不错	ye bu cuo
在家里	zai jia li
第二次	di er ci
怎么样了	zen me yang le
一段时间	yi duan shi jian
我听说	wo ting shuo
带来了	dai lai le
我也没	wo ye mei
你们这些	ni men zhe xie
都这么	dou zhe me
我父亲	wo fu qin
我也喜欢	wo ye xi huan
有一些	you yi xie
不晓得	bu xiao de
没必要	mei bi yao
希望能	xi wang neng
严重的	yan zhong de
我保证	wo bao zheng
看着我	kan zhe wo
没见过	mei jian guo
没时间	mei shi jian
就是在	jiu shi zai
了一个	le yi ge
我要你	wo yao ni
去哪里	qu na li
所有人都	suo you ren dou
小伙子	xiao huo zi
以为你	yi wei ni
那些人	na xie ren
最重要的	zui zhong yao de
委员会	wei yuan hui
安全的	an quan de
这东西	zhe dong xi
完成了	wan cheng le
我也有	wo ye you
保险公司	bao xian gong si
把我们	ba wo men
他们要	ta men yao
情况下	qing kuang xia
伟大的	wei da de
他不是	ta bu shi
不见了	bu jian le
那你就	na ni jiu
指的是	zhi de shi
还以为	hai yi wei
研究生	yan jiu sheng
好多人	hao duo ren
好朋友	hao peng you
我只能	wo zhi neng
做一个	zuo yi ge
一件事	yi jian shi
我们都是	wo men dou shi
见到你	jian dao ni
但现在	dan xian zai
我的心	wo de xin
才知道	cai zhi dao
现在已经	xian zai yi jing
这种人	zhe zhong ren
好好的	hao hao de
都已经	dou yi jing
工作人员	gong zuo ren yuan
恭喜你	gong xi ni
我们能	wo men neng
回学校	hui xue xiao
我不要	wo bu yao
他已经	ta yi jing
开心的	kai xin de
我也在	wo ye zai
好多了	hao duo le
刚开始	gang kai shi
我女儿	wo nv er
啊啊啊啊	a a a a
因为她	yin wei ta
意识到	yi shi dao
有限责任公司	you xian ze ren gong si
我准备	wo zhun bei
很不错	hen bu cuo
不一定	bu yi ding
我们把	wo men ba
大学生	da xue sheng
的故事	de gu shi
我肯定	wo ken ding
可不是	ke bu shi
别忘了	bie wang le
你们要	ni men yao
设计的	she ji de
带我去	dai wo qu
不是很	bu shi hen
我跟你	wo gen ni
这首歌	zhe shou ge
这个地方	zhe ge di fang
这两个	zhe liang ge
睡着了	shui zhao le
还有什么	hai you shen me
有人说	you ren shuo
朋友们	peng you men
我也会	wo ye hui
只有一个	zhi you yi ge
什么吗	shen me ma
大概是	da gai shi
为什么会	wei shen me hui
一般的	yi ban de
这么快	zhe me kuai
一下子	yi xia zi
开玩笑	kai wan xiao
之前的	zhi qian de
长大了	zhang da le
为自己	wei zi ji
门户网站	men hu wang zhan
还真是	hai zhen shi
放弃了	fang qi le
机器人	ji qi ren
第一天	di yi tian
无论是	wu lun shi
为我们	wei wo men
或者是	huo zhe shi
第二个	di er ge
电视台	dian shi tai
当事人	dang shi ren
上班了	shang ban le
有多少	you duo shao
我马上	wo ma shang
伙计们	huo ji men
这个时候	zhe ge shi hou
你干嘛	ni gan ma
发现的	fa xian de
可以把	ke yi ba
就觉得	jiu jue de
小可爱	xiao ke ai
就够了	jiu gou le
完美的	wan mei de
这么大	zhe me da
身份证	shen fen zheng
的一个	de yi ge
我说了	wo shuo le
我刚才	wo gang cai
他自己	ta zi ji
如果你想	ru guo ni xiang
时间的	shi jian de
到底是	dao di shi
还记得	hai ji de
联系方式	lian xi fang shi
我发誓	wo fa shi
然后再	ran hou zai
很简单	hen jian dan
我看到了	wo kan dao le
没事了	mei shi le
是可以	shi ke yi
求你了	qiu ni le
已经有	yi jing you
不就是	bu jiu shi
我们俩	wo men lia
很久了	hen jiu le
如果没有	ru guo mei you
这种情况	zhe zhong qing kuang
就不要	jiu bu yao
很好的	hen hao de
睡觉了	shui jiao le
你这么	ni zhe me
什么意思	shen me yi si
从来没	cong lai mei
请不要	qing bu yao
未来的	wei lai de
选择了	xuan ze le
进行了	jin xing le
怎么做	zen me zuo
哈尔滨	ha er bin
小孩子	xiao hai zi
您可以	nin ke yi
是非常	shi fei chang
还不如	hai bu ru
那是我	na shi wo
相信你	xiang xin ni
怎么这么	zen me zhe me
留下来	liu xia lai
感觉你	gan jue ni
我都不知道	wo dou bu zhi dao
你看看	ni kan kan
工程师	gong cheng shi
不用了	bu yong le
我一个人	wo yi ge ren
明白了	ming bai le
一个小时	yi ge xiao shi
这样就	zhe yang jiu
出去了	chu qu le
要不然	yao bu ran
先生们	xian sheng men
计算机	ji suan ji
最后一个	zui hou yi ge
同时也	tong shi ye
意思是	yi si shi
欢迎你	huan ying ni
你不用	ni bu yong
我有点	wo you dian
都不能	dou bu neng
小姑娘	xiao gu niang
真实的	zhen shi de
能看到	neng kan dao
可以让	ke yi rang
笔记本	bi ji ben
过程中	guo cheng zhong
有两个	you liang ge
忘记了	wang ji le
在网上	zai wang shang
主持人	zhu chi ren
看起来像	kan qi lai xiang
我决定	wo jue ding
我还要	wo hai yao
我在这里	wo zai zhe li
最重要	zui zhong yao
就已经	jiu yi jing
圣诞节	sheng dan jie
这么早	zhe me zao
认真的	ren zhen de
很好看	hen hao kan
有一次	you yi ci
万美元	wan mei yuan
设计师	she ji shi
他知道	ta zhi dao
只需要	zhi xu yao
不行了	bu xing le
著名的	zhu ming de
摄影师	she ying shi
都不是	dou bu shi
受害者	shou hai zhe
我是在	wo shi zai
我愿意	wo yuan yi
有这么	you zhe me
三个月	san ge yue
我都是	wo dou shi
弗兰克	fu lan ke
里面有	li mian you
在一个	zai yi ge
不愿意	bu yuan yi
很漂亮	hen piao liang
做了什么	zuo le shen me
是最好的	shi zui hao de
实现了	shi xian le
负责人	fu ze ren
重点是	zhong dian shi
解决了	jie jue le
这样啊	zhe yang a
我们想	wo men xiang
你妈妈	ni ma ma
这么晚	zhe me wan
你也要	ni ye yao
感觉到	gan jue dao
可能性	ke neng xing
参加了	can jia le
我很高兴	wo hen gao xing
跟他们	gen ta men
都知道	dou zhi dao
就像是	jiu xiang shi
准备好了	zhun bei hao le
消失了	xiao shi le
当我们	dang wo men
化妆品	hua zhuang pin
不会有	bu hui you
改变了	gai bian le
必要的	bi yao de
都觉得	dou jue de
最后一次	zui hou yi ci
提供了	ti gong le
在那边	zai na bian
发动机	fa dong ji
我打算	wo da suan
他们有	ta men you
来看看	lai kan kan
这时候	zhe shi hou
你在哪里	ni zai na li
你跟我	ni gen wo
怎么不	zen me bu
还有很多	hai you hen duo
我当然	wo dang ran
我需要你	wo xu yao ni
好消息	hao xiao xi
不觉得	bu jue de
你也可以	ni ye ke yi
你的名字	ni de ming zi
谈恋爱	tan lian ai
就是个	jiu shi ge
我看你	wo kan ni
一个人的	yi ge ren de
都一样	dou yi yang
你好吗	ni hao ma
一直是	yi zhi shi
发生在	fa sheng zai
简直是	jian zhi shi
青少年	qing shao nian
那样的	na yang de
我的名字	wo de ming zi
市场经济	shi chang jing ji
不只是	bu zhi shi
他不会	ta bu hui
什么啊	shen me a
有趣的	you qu de
让你们	rang ni men
不是吧	bu shi ba
我错了	wo cuo le
你就会	ni jiu hui
会让你	hui rang ni
出去玩	chu qu wan
这才是	zhe cai shi
我们还是	wo men hai shi
我看了	wo kan le
但是他	dan shi ta
就是因为	jiu shi yin wei
西班牙	xi ban ya
你的手	ni de shou
最喜欢	zui xi huan
是那个	shi na ge
一个星期	yi ge xing qi
真好看	zhen hao kan
是我们的	shi wo men de
原谅我	yuan liang wo
很明显	hen ming xian
忍不住	ren bu zhu
我要是	wo yao shi
当然了	dang ran le
我希望你	wo xi wang ni
我们学校	wo men xue xiao
杀了他	sha le ta
范围内	fan wei nei
好好休息	hao hao xiu xi
我昨晚	wo zuo wan
别说了	bie shuo le
了解一下	liao jie yi xia
那里的	na li de
还不够	hai bu gou
到这里	dao zhe li
有效的	you xiao de
给你看	gei ni kan
不认识	bu ren shi
服务器	fu wu qi
可是你	ke shi ni
只是个	zhi shi ge
不适合	bu shi he
根本不	gen ben bu
你回来	ni hui lai
看一下	kan yi xia
你的朋友	ni de peng you
我认识	wo ren shi
不舒服	bu shu fu
小伙伴	xiao huo ban
无论如何	wu lun ru he
自行车	zi xing che
能找到	neng zhao dao
我曾经	wo ceng jing
说真的	shuo zhen de
不小心	bu xiao xin
才发现	cai fa xian
生活中	sheng huo zhong
看电影	kan dian ying
不会的	bu hui de
城市的	cheng shi de
你和我	ni he wo
但还是	dan hai shi
只是在	zhi shi zai
一系列	yi xi lie
应该会	ying gai hui
一点都	yi dian dou
看看你	kan kan ni
互联网	hu lian wang
喜欢我	xi huan wo
研究所	yan jiu suo
你刚才	ni gang cai
错过了	cuo guo le
进一步	jin yi bu
那个时候	na ge shi hou
非常好	fei chang hao
就是了	jiu shi le
在那儿	zai na er
良好的	liang hao de
我是一个	wo shi yi ge
不错啊	bu cuo a
只有我	zhi you wo
艺术家	yi shu jia
增加了	zeng jia le
一方面	yi fang mian
就是那个	jiu shi na ge
你爸爸	ni ba ba
我的手	wo de shou
知道自己	zhi dao zi ji
是这个	shi zhe ge
加拿大	jia na da
我总是	wo zong shi
是假的	shi jia de
不希望	bu xi wang
我明白	wo ming bai
听说你	ting shuo ni
小心点	xiao xin dian
另一方面	ling yi fang mian
遇到了	yu dao le
问一下	wen yi xia
不明白	bu ming bai
感受到	gan shou dao
总觉得	zong jue de
我说过	wo shuo guo
我第一次	wo di yi ci
不重要	bu zhong yao
这就去	zhe jiu qu
注意到	zhu yi dao
关键词	guan jian ci
你还在	ni hai zai
你是否	ni shi fou
那么好	na me hao
我来了	wo lai le
就是这个	jiu shi zhe ge
我很喜欢	wo hen xi huan
这辈子	zhe bei zi
哪里有	na li you
是怎么回事	shi zen me hui shi
旅行社	lv xing she
我知道了	wo zhi dao le
电子邮件	dian zi you jian
就是为了	jiu shi wei le
感冒了	gan mao le
提出了	ti chu le
建立了	jian li le
我和你	wo he ni
收到了	shou dao le
出版社	chu ban she
一下吧	yi xia ba
毕业生	bi ye sheng
之所以	zhi suo yi
支持你	zhi chi ni
把他们	ba ta men
嘿嘿嘿	hei hei hei
太大了	tai da le
博物馆	bo wu guan
我公司	wo gong si
还好吧	hai hao ba
经历了	jing li le
没那么	mei na me
但他们	dan ta men
毕业了	bi ye le
我爸爸	wo ba ba
詹姆斯	zhan mu si
管理员	guan li yuan
这只是	zhe zhi shi
还是在	hai shi zai
应该有	ying gai you
女士们	nv shi men
没有我	mei you wo
我也很	wo ye hen
要注意	yao zhu yi
我讨厌	wo tao yan
过来了	guo lai le
不客气	bu ke qi
恭喜恭喜	gong xi gong xi
成功了	cheng gong le
叫什么	jiao shen me
你在哪	ni zai na
我想说	wo xiang shuo
两个月	liang ge yue
昨天晚上	zuo tian wan shang
中国人	zhong guo ren
那么大	na me da
取得了	qu de le
看见了	kan jian le
今天晚上	jin tian wan shang
我就想	wo jiu xiang
不好看	bu hao kan
很大啊	hen da a
还是会	hai shi hui
看到的	kan dao de
站起来	zhan qi lai
科学家	ke xue jia
所以就	suo yi jiu
已经开始	yi jing kai shi
同一个	tong yi ge
无所谓	wu suo wei
一般都	yi ban dou
再加上	zai jia shang
明显的	ming xian de
带你去	dai ni qu
就应该	jiu ying gai
形成了	xing cheng le
我每次	wo mei ci
工作中	gong zuo zhong
慢慢来	man man lai
在中国	zai zhong guo
解决方案	jie jue fang an
那是因为	na shi yin wei
你有什么	ni you shen me
美国人	mei guo ren
都喜欢	dou xi huan
注意安全	zhu yi an quan
市场上	shi chang shang
今天早上	jin tian zao shang
我从来	wo cong lai
可以说是	ke yi shuo shi
想办法	xiang ban fa
他们把	ta men ba
可能有	ke neng you
联系人	lian xi ren
这就是我	zhe jiu shi wo
不能让	bu neng rang
数据库	shu ju ku
有利于	you li yu
这些东西	zhe xie dong xi
下个月	xia ge yue
很好吃	hen hao chi
迈克尔	mai ke er
怪不得	guai bu de
供应商	gong ying shang
公务员	gong wu yuan
就是说	jiu shi shuo
有一点	you yi dian
有任何	you ren he
永远不会	yong yuan bu hui
陌生人	mo sheng ren
我还想	wo hai xiang
一起来	yi qi lai
到一个	dao yi ge
不是的	bu shi de
所在地	suo zai di
就算了	jiu suan le
很奇怪	hen qi guai
快乐的	kuai le de
不是我的	bu shi wo de
那是什么	na shi shen me
我就要	wo jiu yao
可以啊	ke yi a
承担责任	cheng dan ze ren
漂亮的	piao liang de
要知道	yao zhi dao
许可证	xu ke zheng
这可是	zhe ke shi
我老公	wo lao gong
自身的	zi shen de
检察官	jian cha guan
多吃点	duo chi dian
考虑到	kao lv dao
浏览器	liu lan qi
我只有	wo zhi you
投资者	tou zi zhe
市政府	shi zheng fu
社会主义	she hui zhu yi
适用于	shi yong yu
文件的	wen jian de
我们从	wo men cong
是一家	shi yi jia
好不容易	hao bu rong yi
我忘了	wo wang le
我看见	wo kan jian
才可以	cai ke yi
你说什么	ni shuo shen me
啦啦啦	la la la
拜托你	bai tuo ni
在国内	zai guo nei
找一个	zhao yi ge
不会吧	bu hui ba
小女孩	xiao nv hai
国务院	guo wu yuan
提高了	ti gao le
宏观调控	hong guan tiao kong
问一句	wen yi ju
先进的	xian jin de
从来不	cong lai bu
感兴趣	gan xing qu
总经理	zong jing li
这段时间	zhe duan shi jian
是时候	shi shi hou
打电话给	da dian hua gei
感谢你	gan xie ni
消费者	xiao fei zhe
基础上	ji chu shang
给了我	gei le wo
充满了	chong man le
不相信	bu xiang xin
千万别	qian wan bie
本来就是	ben lai jiu shi
是中国	shi zhong guo
有点像	you dian xiang
不存在	bu cun zai
是一样的	shi yi yang de
我真是	wo zhen shi
常见的	chang jian de
在床上	zai chuang shang
帮我们	bang wo men
经销商	jing xiao shang
不代表	bu dai biao
加油啊	jia you a
你的脸	ni de lian
一次性	yi ci xing
谁知道	shei zhi dao
谁知道	shui zhi dao
发生了什么	fa sheng le shen me
做的事	zuo de shi
希望你能	xi wang ni neng
用户名	yong hu ming
我的人	wo de ren
不管是	bu guan shi
觉得你	jue de ni
绝对是	jue dui shi
其中一个	qi zhong yi ge
很可爱	hen ke ai
我见过	wo jian guo
不会再	bu hui zai
本公司	ben gong si
让我来	rang wo lai
停下来	ting xia lai
分公司	fen gong si
不太好	bu tai hao
你才是	ni cai shi
你在这里	ni zai zhe li
平方米	ping fang mi
还有个	hai you ge
机动车	ji dong che
复印件	fu yin jian
这本书	zhe ben shu
那么久	na me jiu
合理的	he li de
好开心	hao kai xin
指挥官	zhi hui guan
操作系统	cao zuo xi tong
真实性	zhen shi xing
申请人	shen qing ren
不怎么	bu zen me
喜欢的人	xi huan de ren
看见你	kan jian ni
开发商	kai fa shang
有限公司	you xian gong si
国内外	guo nei wai
这都是	zhe dou shi
吃火锅	chi huo guo
你认识	ni ren shi
近年来	jin nian lai
搜索引擎	sou suo yin qing
我一定会	wo yi ding hui
我终于	wo zhong yu
我们今天	wo men jin tian
我买了	wo mai le
下一页	xia yi ye
相当于	xiang dang yu
新手上路	xin shou shang lu
老实说	lao shi shuo
果然是	guo ran shi
详细信息	xiang xi xin xi
收到后	shou dao hou
自治区	zi zhi qu
同学们	tong xue men
人民币	ren min bi
教育部	jiao yu bu
行政部门	xing zheng bu men
江苏省	jiang su sheng
等你回来	deng ni hui lai
会员价	hui yuan jia
广州市	guang zhou shi
浙江省	zhe jiang sheng
市场价	shi chang jia
去那里	qu na li
摄像头	she xiang tou
中华人民共和国	zhong hua ren min gong he guo
上海市	shang hai shi
等方面	deng fang mian
联系电话	lian xi dian hua
一个是	yi ge shi
犹太人	you tai ren
没有任何	mei you ren he
发布时间	fa bu shi jian
经济发展	jing ji fa zhan
邮政编码	you zheng bian ma
多媒体	duo mei ti
股份有限公司	gu fen you xian gong si
合法权益	he fa quan yi
行政主管	xing zheng zhu guan
我估计	wo gu ji
没看过	mei kan guo
更新时间	geng xin shi jian
用人单位	yong ren dan wei
新加坡	xin jia po
阅读权限	yue du quan xian
过两天	guo liang tian
在线时间	zai xian shi jian
无门无派	wu men wu pai
充分发挥	chong fen fa hui
深圳市	shen zhen shi
主管部门	zhu guan bu men
以后就	yi hou jiu
决定了	jue ding le
发表于	fa biao yu
跟你们	gen ni men
阅读者	yue du zhe
电子商务	dian zi shang wu
点击数	dian ji shu
版权所有	ban quan suo you
分手了	fen shou le
人民政府	ren min zheng fu
注册时间	zhu ce shi jian
贡献值	gong xian zhi
上一页	shang yi ye
北京市	bei jing shi
群众的	qun zhong de
责任编辑	ze ren bian ji
发布日期	fa bu ri qi
广东省	guang dong sheng
此主题	ci zhu ti
人民法院	ren min fa yuan
好评度	hao ping du
有关规定	you guan gui ding
执行时间	zhi xing shi jian
本论坛	ben lun tan
还不知道	hai bu zhi dao
我根本	wo gen ben
本网站	ben wang zhan
信息化	xin xi hua
是哪个	shi na ge
相关图片	xiang guan tu pian
运行环境	yun xing huan jing
三个代表	san ge dai biao
授权方式	shou quan fang shi
直辖市	zhi xia shi
而且是	er qie shi
收藏本页	shou cang ben ye
数据查询	shu ju cha xun
软件类别	ruan jian lei bie
部委办	bu wei ban
好漂亮	hao piao liang
这样的人	zhe yang de ren
好久了	hao jiu le
电话号码	dian hua hao ma
舍不得	she bu de
你说我	ni shuo wo
一整天	yi zheng tian
那就好	na jiu hao
和你一起	he ni yi qi
有一定	you yi ding
我经常	wo jing chang
对我说	dui wo shuo
几个月	ji ge yue
只有你	zhi you ni
产生了	chan sheng le
不符合	bu fu he
解决问题	jie jue wen ti
发表时间	fa biao shi jian
杀了你	sha le ni
身体健康	shen ti jian kang
我早就	wo zao jiu
又开始	you kai shi
超级版主	chao ji ban zhu
有好多	you hao duo
把这些	ba zhe xie
完全是	wan quan shi
这孩子	zhe hai zi
不是一个	bu shi yi ge
前两天	qian liang tian
明信片	ming xin pian
在自己	zai zi ji
早知道	zao zhi dao
我心里	wo xin li
有几个	you ji ge
一个个	yi ge ge
可以看到	ke yi kan dao
比如说	bi ru shuo
好羡慕	hao xian mu
你一定要	ni yi ding yao
一下吗	yi xia ma
有道理	you dao li
这样的话	zhe yang de hua
就算是	jiu suan shi
也可能	ye ke neng
到处都是	dao chu dou shi
我天天	wo tian tian
也一样	ye yi yang
的女孩	de nv hai
来找你	lai zhao ni
跟我一起	gen wo yi qi
安全生产	an quan sheng chan
我今晚	wo jin wan
不要让	bu yao rang
你他妈的	ni ta ma de
看不懂	kan bu dong
写字楼	xie zi lou
可能要	ke neng yao
你可能	ni ke neng
不是啊	bu shi a
不管怎样	bu guan zen yang
看着你	kan zhe ni
我对你	wo dui ni
人力资源	ren li zi yuan
也不要	ye bu yao
现代化	xian dai hua
有必要	you bi yao
个小时	ge xiao shi
总有一天	zong you yi tian
下来了	xia lai le
只是一个	zhi shi yi ge
获得了	huo de le
有兴趣	you xing qu
不用担心	bu yong dan xin
还有你	hai you ni
我的孩子	wo de hai zi
有钱人	you qian ren
给大家	gei da jia
我看看	wo kan kan
就走了	jiu zou le
还有我	hai you wo
就好像	jiu hao xiang
不允许	bu yun xu
文章来源	wen zhang lai yuan
工作室	gong zuo shi
农产品	nong chan pin
我们自己	wo men zi ji
结束后	jie shu hou
一分钟	yi fen zhong
原因是	yuan yin shi
中小企业	zhong xiao qi ye
澳大利亚	ao da li ya
你愿意	ni yuan yi
不是为了	bu shi wei le
我小时候	wo xiao shi hou
多久了	duo jiu le
现在才	xian zai cai
不会是	bu hui shi
就是他	jiu shi ta
说的是	shuo de shi
呜呜呜	wu wu wu
朋友圈	peng you quan
一晚上	yi wan shang
就不用	jiu bu yong
你没事吧	ni mei shi ba
我就说	wo jiu shuo
一小时	yi xiao shi
还好吗	hai hao ma
在路上	zai lu shang
应用程序	ying yong cheng xu
我不明白	wo bu ming bai
我有一个	wo you yi ge
很清楚	hen qing chu
我喜欢你	wo xi huan ni
如果不是	ru guo bu shi
成为一个	cheng wei yi ge
任何东西	ren he dong xi
我不管	wo bu guan
大晚上	da wan shang
注意身体	zhu yi shen ti
成为了	cheng wei le
这样子	zhe yang zi
我的生活	wo de sheng huo
可以通过	ke yi tong guo
过生日	guo sheng ri
最喜欢的	zui xi huan de
这些都是	zhe xie dou shi
除非你	chu fei ni
有意思	you yi si
看完了	kan wan le
董事会	dong shi hui
有效期	you xiao qi
他就是	ta jiu shi
应该说	ying gai shuo
有这个	you zhe ge
更好地	geng hao de
欢迎您	huan ying nin
下雨了	xia yu le
该公司	gai gong si
有这种	you zhe zhong
星期五	xing qi wu
为了让	wei le rang
有的人	you de ren
火车站	huo che zhan
不是因为	bu shi yin wei
让大家	rang da jia
本来想	ben lai xiang
就只有	jiu zhi you
这个名字	zhe ge ming zi
房间里	fang jian li
这一次	zhe yi ci
羽绒服	yu rong fu
即使是	ji shi shi
就一直	jiu yi zhi
太可爱了	tai ke ai le
危险的	wei xian de
只剩下	zhi sheng xia
特别的	te bie de
要是你	yao shi ni
葡萄酒	pu tao jiu
处理的	chu li de
我没事	wo mei shi
我老婆	wo lao po
你来了	ni lai le
你们家	ni men jia
墨西哥	mo xi ge
好东西	hao dong xi
国家安全	guo jia an quan
看不见	kan bu jian
管理人员	guan li ren yuan
这样一个	zhe yang yi ge
让别人	rang bie ren
竞争力	jing zheng li
真不错	zhen bu cuo
一个女人	yi ge nv ren
什么情况	shen me qing kuang
不好吃	bu hao chi
把它们	ba ta men
不超过	bu chao guo
这位是	zhe wei shi
小学生	xiao xue sheng
你还好吗	ni hai hao ma
联系我们	lian xi wo men
只能说	zhi neng shuo
欢迎来到	huan ying lai dao
自己是	zi ji shi
你怎么了	ni zen me le
我也不会	wo ye bu hui
一个男人	yi ge nan ren
像这样	xiang zhe yang
什么人	shen me ren
不再是	bu zai shi
山东省	shan dong sheng
看来我	kan lai wo
及其他	ji qi ta
千万不要	qian wan bu yao
对自己的	dui zi ji de
没吃过	mei chi guo
创造了	chuang zao le
好几个	hao ji ge
跟你一样	gen ni yi yang
证券交易所	zheng quan jiao yi suo
还有人	hai you ren
半小时	ban xiao shi
五分钟	wu fen zhong
经营者	jing ying zhe
你是我的	ni shi wo de
都这样	dou zhe yang
很遗憾	hen yi han
需要你	xu yao ni
易烊千玺	yi yang qian xi
我宁愿	wo ning yuan
最后的	zui hou de
羡慕你	xian mu ni
留下了	liu xia le
去找你	qu zhao ni
我都会	wo dou hui
我还能	wo hai neng
下去了	xia qu le
或其他	huo qi ta
难道不是	nan dao bu shi
据了解	ju liao jie
用户组	yong hu zu
就喜欢	jiu xi huan
达到了	da dao le
稳定的	wen ding de
关键字	guan jian zi
我开始	wo kai shi
非常感谢	fei chang gan xie
就不是	jiu bu shi
在我们的	zai wo men de
北京的	bei jing de
喜欢吃	xi huan chi
肯定有	ken ding you
志愿者	zhi yuan zhe
太累了	tai lei le
放假了	fang jia le
因为有	yin wei you
已成为	yi cheng wei
明天去	ming tian qu
因为是	yin wei shi
看来是	kan lai shi
这么多年	zhe me duo nian
大家一起	da jia yi qi
克里斯	ke li si
我听到	wo ting dao
等着你	deng zhe ni
可不可以	ke bu ke yi
永远都	yong yuan dou
我永远	wo yong yuan
那是你	na shi ni
麻烦你	ma fan ni
公安机关	gong an ji guan
老年人	lao nian ren
不清楚	bu qing chu
在他的	zai ta de
一起玩	yi qi wan
都不敢	dou bu gan
注册会员	zhu ce hui yuan
冰淇淋	bing qi lin
一大堆	yi da dui
加油哦	jia you o
但是在	dan shi zai
一个字	yi ge zi
挺好看的	ting hao kan de
发表评论	fa biao ping lun
求求你	qiu qiu ni
更多的	geng duo de
在一起了	zai yi qi le
什么都没有	shen me dou mei you
重要思想	zhong yao si xiang
会成为	hui cheng wei
现在又	xian zai you
客户端	ke hu duan
找工作	zhao gong zuo
致力于	zhi li yu
有许多	you xu duo
不在乎	bu zai hu
你明天	ni ming tian
以为是	yi wei shi
很有趣	hen you qu
环境保护	huan jing bao hu
和我一样	he wo yi yang
绝对不会	jue dui bu hui
另外一个	ling wai yi ge
这些是	zhe xie shi
更重要	geng zhong yao
工作经验	gong zuo jing yan
类似的	lei si de
我这边	wo zhe bian
给别人	gei bie ren
真希望	zhen xi wang
会出现	hui chu xian
信息网	xin xi wang
你一个人	ni yi ge ren
你还要	ni hai yao
我会把	wo hui ba
仅仅是	jin jin shi
你告诉我	ni gao su wo
和你们	he ni men
喜欢他	xi huan ta
我居然	wo ju ran
去哪了	qu na le
你们可以	ni men ke yi
开发区	kai fa qu
男孩子	nan hai zi
劳动者	lao dong zhe
我们之间	wo men zhi jian
情人节	qing ren jie
时间内	shi jian nei
管理办法	guan li ban fa
领导干部	ling dao gan bu
你不懂	ni bu dong
那个是	na ge shi
太晚了	tai wan le
节日快乐	jie ri kuai le
怎么还	zen me hai
怎么还	zen me huan
我想去	wo xiang qu
我不懂	wo bu dong
不知道为什么	bu zhi dao wei shen me
形式的	xing shi de
是没有	shi mei you
今天下午	jin tian xia wu
县级以上	xian ji yi shang
统一的	tong yi de
永远是	yong yuan shi
建筑物	jian zhu wu
每一天	mei yi tian
事业单位	shi ye dan wei
同性恋	tong xing lian
那也是	na ye shi
没事儿	mei shi er
什么也	shen me ye
她已经	ta yi jing
左右的	zuo you de
认识你	ren shi ni
感觉好	gan jue hao
一个新的	yi ge xin de
班主任	ban zhu ren
知识的	zhi shi de
打麻将	da ma jiang
留在这里	liu zai zhe li
表现出	biao xian chu
不得了	bu de le
不得了	bu de liao
你们了	ni men le
不要太	bu yao tai
取决于	qu jue yu
多年来	duo nian lai
我也不想	wo ye bu xiang
把你的	ba ni de
我相信你	wo xiang xin ni
想起来	xiang qi lai
好一点	hao yi dian
我说你	wo shuo ni
就必须	jiu bi xu
宝贝儿	bao bei er
以下简称	yi xia jian cheng
实际情况	shi ji qing kuang
一个问题	yi ge wen ti
毕竟是	bi jing shi
被称为	bei cheng wei
您还没有	nin hai mei you
用什么	yong shen me
有什么关系	you shen me guan xi
知识产权	zhi shi chan quan
这个月	zhe ge yue
你说的是	ni shuo de shi
外星人	wai xing ren
习惯了	xi guan le
自动化	zi dong hua
进去了	jin qu le
迟到了	chi dao le
玩游戏	wan you xi
一起吃	yi qi chi
影响力	ying xiang li
我们这边	wo men zhe bian
指定的	zhi ding de
您现在	nin xian zai
现在要	xian zai yao
显示器	xian shi qi
就是啊	jiu shi a
目的是	mu di shi
典型的	dian xing de
相结合	xiang jie he
或者其他	huo zhe qi ta
第一条	di yi tiao
毛泽东	mao ze dong
搞砸了	gao za le
称之为	cheng zhi wei
联系地址	lian xi di zhi
采用了	cai yong le
可以直接	ke yi zhi jie
监督管理	jian du guan li
以外的	yi wai de
有这样	you zhe yang
会告诉你	hui gao su ni
我去了	wo qu le
自然的	zi ran de
却没有	que mei you
很正常	hen zheng chang
以后我	yi hou wo
说话了	shuo hua le
快回来	kuai hui lai
越来越多	yue lai yue duo
小时内	xiao shi nei
吃什么	chi shen me
生病了	sheng bing le
领导小组	ling dao xiao zu
老百姓	lao bai xing
你每天	ni mei tian
传说中的	chuan shuo zhong de
到最后	dao zui hou
活动中	huo dong zhong
不了解	bu liao jie
麻烦了	ma fan le
很可能	hen ke neng
重要的是	zhong yao de shi
下雪了	xia xue le
应该在	ying gai zai
没找到	mei zhao dao
这一天	zhe yi tian
责任感	ze ren gan
当前位置	dang qian wei zhi
十一五	shi yi wu
该怎么办	gai zen me ban
脑子里	nao zi li
去医院	qu yi yuan
这些都	zhe xie dou
我可不	wo ke bu
分辨率	fen bian lv
不是你的	bu shi ni de
浏览次数	liu lan ci shu
既然你	ji ran ni
老人家	lao ren jia
字符串	zi fu chuan
重要性	zhong yao xing
我要把	wo yao ba
下一步	xia yi bu
要不是	yao bu shi
太美了	tai mei le
注意事项	zhu yi shi xiang
任何一个	ren he yi ge
不是要	bu shi yao
目标是	mu biao shi
一点也不	yi dian ye bu
一直都是	yi zhi dou shi
听到了	ting dao le
副主任	fu zhu ren
也希望	ye xi wang
应当在	ying dang zai
技术支持	ji shu zhi chi
行政机关	xing zheng ji guan
共产党员	gong chan dang yuan
棒棒哒	bang bang da
怎么看	zen me kan
这么多人	zhe me duo ren
没看见	mei kan jian
这种感觉	zhe zhong gan jue
没事吧	mei shi ba
跟他说	gen ta shuo
售后服务	shou hou fu wu
这么想	zhe me xiang
差不多了	cha bu duo le
一口气	yi kou qi
说得对	shuo de dui
和你一样	he ni yi yang
我跟你说	wo gen ni shuo
请问你	qing wen ni
经营的	jing ying de
我身上	wo shen shang
不仅是	bu jin shi
运动员	yun dong yuan
我的意思	wo de yi si
爱好者	ai hao zhe
历史的	li shi de
她不是	ta bu shi
介绍了	jie shao le
他认为	ta ren wei
高速公路	gao su gong lu
行政许可	xing zheng xu ke
一模一样	yi mu yi yang
服务员	fu wu yuan
只是为了	zhi shi wei le
谢谢您	xie xie nin
不是有	bu shi you
本条例	ben tiao li
也许会	ye xu hui
失败了	shi bai le
浪费时间	lang fei shi jian
在上面	zai shang mian
痛苦的	tong ku de
那一天	na yi tian
石家庄	shi jia zhuang
三个人	san ge ren
什么地方	shen me di fang
喝一杯	he yi bei
一大早	yi da zao
在这种	zai zhe zhong
洛杉矶	luo shan ji
发现自己	fa xian zi ji
我确实	wo que shi
一个地方	yi ge di fang
看电视	kan dian shi
打招呼	da zhao hu
只要有	zhi yao you
周杰伦	zhou jie lun
他们就	ta men jiu
这就是你	zhe jiu shi ni
这是他	zhe shi ta
自己去	zi ji qu
就因为	jiu yin wei
房子里	fang zi li
好主意	hao zhu yi
世界杯	shi jie bei
我做了	wo zuo le
告诉你们	gao su ni men
星期六	xing qi liu
买不起	mai bu qi
罗伯特	luo bo te
存在着	cun zai zhe
不断地	bu duan de
我竟然	wo jing ran
适当的	shi dang de
我看过	wo kan guo
还不能	hai bu neng
完全没有	wan quan mei you
在那个	zai na ge
这是一种	zhe shi yi zhong
好好玩	hao hao wan
安全性	an quan xing
需要我	xu yao wo
加油吧	jia you ba
就会有	jiu hui you
条件下	tiao jian xia
受伤了	shou shang le
是多少	shi duo shao
你说过	ni shuo guo
最好是	zui hao shi
想不到	xiang bu dao
我不在乎	wo bu zai hu
很厉害	hen li hai
如果能	ru guo neng
做不到	zuo bu dao
第一张	di yi zhang
不仅仅是	bu jin jin shi
还是个	hai shi ge
什么鬼	shen me gui
不断提高	bu duan ti gao
但是现在	dan shi xian zai
几个人	ji ge ren
积极性	ji ji xing
那里有	na li you
活下去	huo xia qu
认识了	ren shi le
经纪人	jing ji ren
才开始	cai kai shi
特别喜欢	te bie xi huan
吃多了	chi duo le
每个月	mei ge yue
太快了	tai kuai le
停车场	ting che chang
你不喜欢	ni bu xi huan
一定有	yi ding you
如果在	ru guo zai
可能的	ke neng de
好几天	hao ji tian
合作伙伴	he zuo huo ban
想象的	xiang xiang de
得分儿	de fen er
玩手机	wan shou ji
下载次数	xia zai ci shu
认识到	ren shi dao
进入了	jin ru le
它们的	ta men de
看出来	kan chu lai
文件夹	wen jian jia
比较多	bi jiao duo
买东西	mai dong xi
公司地址	gong si di zhi
好极了	hao ji le
长大的	zhang da de
半个月	ban ge yue
我是你	wo shi ni
听不懂	ting bu dong
试试看	shi shi kan
与我们	yu wo men
长时间	chang shi jian
我是你的	wo shi ni de
你的心	ni de xin
直升机	zhi sheng ji
我不得不	wo bu de bu
我爸妈	wo ba ma
绝不会	jue bu hui
目的地	mu di di
许多人	xu duo ren
任何事	ren he shi
通过了	tong guo le
表现得	biao xian de
这个国家	zhe ge guo jia
这真是	zhe zhen shi
较大的	jiao da de
播放器	bo fang qi
双眼皮	shuang yan pi
第一章	di yi zhang
打印机	da yin ji
我不敢	wo bu gan
一家人	yi jia ren
因为它	yin wei ta
我突然	wo tu ran
初始化	chu shi hua
医院的	yi yuan de
跟我来	gen wo lai
管理者	guan li zhe
我好想	wo hao xiang
自己做	zi ji zuo
马上就要	ma shang jiu yao
大家好	da jia hao
制造业	zhi zao ye
已经成为	yi jing cheng wei
没有啦	mei you la
出租车	chu zu che
各部门	ge bu men
本来是	ben lai shi
奇怪的	qi guai de
严格的	yan ge de
从这里	cong zhe li
以为自己	yi wei zi ji
臭小子	chou xiao zi
好几次	hao ji ci
电影院	dian ying yuan
她现在	ta xian zai
还给我	huan gei wo
我也去	wo ye qu
你的生活	ni de sheng huo
准备去	zhun bei qu
需要一个	xu yao yi ge
他只是	ta zhi shi
没有没有	mei you mei you
健身房	jian shen fang
一直以来	yi zhi yi lai
国家法律	guo jia fa lv
凭什么	ping shen me
有点儿	you dian er
体现了	ti xian le
你就可以	ni jiu ke yi
都是你	dou shi ni
她自己	ta zi ji
自由的	zi you de
再也不	zai ye bu
新产品	xin chan pin
我这么	wo zhe me
一切都是	yi qie dou shi
然后把	ran hou ba
祝福你	zhu fu ni
我又不是	wo you bu shi
法律责任	fa lv ze ren
接受了	jie shou le
信用卡	xin yong ka
我上次	wo shang ci
推荐的	tui jian de
我们认为	wo men ren wei
受到了	shou dao le
新技术	xin ji shu
没事没事	mei shi mei shi
几分钟	ji fen zhong
我很想	wo hen xiang
代理商	dai li shang
给我打电话	gei wo da dian hua
在广州	zai guang zhou
好吃吗	hao chi ma
为他们	wei ta men
那天晚上	na tian wan shang
可以从	ke yi cong
你还不	ni hai bu
飞行员	fei xing yuan
为了你	wei le ni
算了吧	suan le ba
送给你	song gei ni
美美的	mei mei de
有自己	you zi ji
一个朋友	yi ge peng you
是这么	shi zhe me
拿到了	na dao le
没有一个	mei you yi ge
零部件	ling bu jian
了解到	liao jie dao
可以有	ke yi you
外国人	wai guo ren
我最喜欢	wo zui xi huan
知道我	zhi dao wo
吃完了	chi wan le
上海的	shang hai de
你说得对	ni shuo de dui
不出来	bu chu lai
星期天	xing qi tian
好厉害	hao li hai
如果要	ru guo yao
希望大家	xi wang da jia
不知道怎么	bu zhi dao zen me
不方便	bu fang bian
心情不好	xin qing bu hao
完全不	wan quan bu
最近的	zui jin de
下午好	xia wu hao
圣诞快乐	sheng dan kuai le
社会发展	she hui fa zhan
祝你好运	zhu ni hao yun
与此同时	yu ci tong shi
是多么	shi duo me
小家伙	xiao jia huo
所以在	suo yi zai
做生意	zuo sheng yi
我男朋友	wo nan peng you
另一种	ling yi zhong
我看着	wo kan zhe
太好看了	tai hao kan le
先进性教育活动	xian jin xing jiao yu huo dong
只有在	zhi you zai
而我们	er wo men
国家级	guo jia ji
生产企业	sheng chan qi ye
还没睡	hai mei shui
我回去	wo hui qu
就在这里	jiu zai zhe li
那个女人	na ge nv ren
管理工作	guan li gong zuo
侵权行为	qin quan xing wei
诺基亚	nuo ji ya
或者说	huo zhe shuo
商品名称	shang pin ming cheng
把所有	ba suo you
因为我是	yin wei wo shi
有助于	you zhu yu
就来了	jiu lai le
有个人	you ge ren
第二章	di er zhang
高科技	gao ke ji
公交车	gong jiao che
每个人都有	mei ge ren dou you
产品质量	chan pin zhi liang
也不好	ye bu hao
防火墙	fang huo qiang
简单的	jian dan de
你那个	ni na ge
星期一	xing qi yi
放心吧	fang xin ba
主要有	zhu yao you
如果说	ru guo shuo
得不到	de bu dao
标准化	biao zhun hua
去你家	qu ni jia
四川省	si chuan sheng
不确定	bu que ding
摄像机	she xiang ji
十分钟	shi fen zhong
我很好	wo hen hao
就直接	jiu zhi jie
几个小时	ji ge xiao shi
接电话	jie dian hua
哪一个	na yi ge
与本站	yu ben zhan
公司名称	gong si ming cheng
多喝水	duo he shui
我带你	wo dai ni
经历过	jing li guo
候选人	hou xuan ren
积极的	ji ji de
管理局	guan li ju
看看我	kan kan wo
信息技术	xin xi ji shu
相关信息	xiang guan xin xi
但我觉得	dan wo jue de
剪头发	jian tou fa
满意的	man yi de
是那种	shi na zhong
你让我	ni rang wo
你也知道	ni ye zhi dao
这意味着	zhe yi wei zhe
天津市	tian jin shi
不正常	bu zheng chang
那件事	na jian shi
我同学	wo tong xue
好地方	hao di fang
营业执照	ying ye zhi zhao
证券市场	zheng quan shi chang
我们班	wo men ban
跟我一样	gen wo yi yang
有那么	you na me
欢迎光临	huan ying guang lin
不停地	bu ting de
这个样子	zhe ge yang zi
不记得	bu ji de
请注意	qing zhu yi
河南省	he nan sheng
你比我	ni bi wo
未成年人	wei cheng nian ren
拉肚子	la du zi
一下就	yi xia jiu
传感器	chuan gan qi
下一次	xia yi ci
在成都	zai cheng du
对中国	dui zhong guo
中小学	zhong xiao xue
看不出来	kan bu chu lai
可能在	ke neng zai
那个女孩	na ge nv hai
像一个	xiang yi ge
以前是	yi qian shi
那只是	na zhi shi
因为那	yin wei na
和他们	he ta men
不行啊	bu xing a
首先要	shou xian yao
我并不	wo bing bu
基础设施	ji chu she shi
我这辈子	wo zhe bei zi
我要吃	wo yao chi
又没有	you mei you
历史上	li shi shang
也没用	ye mei yong
小游戏	xiao you xi
三明治	san ming zhi
回去的	hui qu de
明确的	ming que de
普通话	pu tong hua
太远了	tai yuan le
去哪儿	qu na er
哪里的	na li de
莫名其妙	mo ming qi miao
拥有的	yong you de
马克思主义	ma ke si zhu yi
无辜的	wu gu de
你过来	ni guo lai
企业家	qi ye jia
或许是	huo xu shi
第一时间	di yi shi jian
残疾人	can ji ren
福建省	fu jian sheng
你老公	ni lao gong
行政法规	xing zheng fa gui
你们好	ni men hao
免费版	mian fei ban
太可怕了	tai ke pa le
不知道啊	bu zhi dao a
休息一下	xiu xi yi xia
绝对不	jue dui bu
几年前	ji nian qian
最后发表	zui hou fa biao
也没什么	ye mei shen me
加油站	jia you zhan
就到了	jiu dao le
造成了	zao cheng le
只要是	zhi yao shi
高度重视	gao du zhong shi
全方位	quan fang wei
我就去	wo jiu qu
警察局	jing cha ju
将成为	jiang cheng wei
定位器	ding wei qi
想到了	xiang dao le
虽然是	sui ran shi
我找到	wo zhao dao
但我想	dan wo xiang
只不过是	zhi bu guo shi
方便面	fang bian mian
就有了	jiu you le
也开始	ye kai shi
天天都	tian tian dou
上半年	shang ban nian
你的意思	ni de yi si
不要说	bu yao shuo
第三章	di san zhang
就那么	jiu na me
这种事情	zhe zhong shi qing
一直没	yi zhi mei
谢谢你们	xie xie ni men
必须有	bi xu you
在医院	zai yi yuan
第一名	di yi ming
我比你	wo bi ni
你朋友	ni peng you
做到了	zuo dao le
建设项目	jian she xiang mu
那么多人	na me duo ren
这些事	zhe xie shi
发现了个	fa xian le ge
也喜欢	ye xi huan
岂不是	qi bu shi
党组织	dang zu zhi
大半夜	da ban ye
聪明的	cong ming de
来到这里	lai dao zhe li
管理部门	guan li bu men
再一次	zai yi ci
我想吃	wo xiang chi
只知道	zhi zhi dao
笑死我了	xiao si wo le
圣诞老人	sheng dan lao ren
有些事	you xie shi
第三个	di san ge
只是我	zhi shi wo
合法性	he fa xing
好多年	hao duo nian
第一步	di yi bu
上厕所	shang ce suo
版权归	ban quan gui
在做什么	zai zuo shen me
我回来	wo hui lai
你还会	ni hai hui
你们在	ni men zai
今天在	jin tian zai
我为什么	wo wei shen me
进来的	jin lai de
你想要的	ni xiang yao de
幸运的	xing yun de
出门了	chu men le
爸爸的	ba ba de
友情链接	you qing lian jie
拜托了	bai tuo le
每一次	mei yi ci
这样吧	zhe yang ba
又来了	you lai le
律师事务所	lv shi shi wu suo
不要这样	bu yao zhe yang
没发现	mei fa xian
较高的	jiao gao de
就成了	jiu cheng le
我们公司	wo men gong si
全球化	quan qiu hua
认为是	ren wei shi
全都是	quan dou shi
帮助你	bang zhu ni
各自的	ge zi de
建筑面积	jian zhu mian ji
新的一年	xin de yi nian
一路顺风	yi lu shun feng
那么快	na me kuai
多一点	duo yi dian
从哪里	cong na li
运营商	yun ying shang
请联系	qing lian xi
真的假的	zhen de jia de
安徽省	an hui sheng
大长腿	da chang tui
这个东西	zhe ge dong xi
就没了	jiu mei le
芝加哥	zhi jia ge
看到他	kan dao ta
内蒙古	nei meng gu
蛋白质	dan bai zhi
打电话给我	da dian hua gei wo
那么早	na me zao
农民工	nong min gong
能理解	neng li jie
不承担	bu cheng dan
简体中文	jian ti zhong wen
来不及	lai bu ji
赢得了	ying de le
都没了	dou mei le
科学技术	ke xue ji shu
我感到	wo gan dao
就是好	jiu shi hao
我的儿子	wo de er zi
不一样了	bu yi yang le
做朋友	zuo peng you
遥控器	yao kong qi
派出所	pai chu suo
第二条	di er tiao
在工作	zai gong zuo
一般人	yi ban ren
集团公司	ji tuan gong si
都是这样	dou shi zhe yang
完全可以	wan quan ke yi
物业管理	wu ye guan li
休息了	xiu xi le
肯定的	ken ding de
他是一个	ta shi yi ge
是如此	shi ru ci
不值得	bu zhi de
你看你	ni kan ni
到你了	dao ni le
固定资产	gu ding zi chan
再说了	zai shuo le
取消了	qu xiao le
这小子	zhe xiao zi
我的家人	wo de jia ren
违法行为	wei fa xing wei
高等学校	gao deng xue xiao
再见了	zai jian le
那孩子	na hai zi
以后会	yi hou hui
意义的	yi yi de
大自然	da zi ran
客户服务	ke hu fu wu
就对了	jiu dui le
真不知道	zhen bu zhi dao
吸血鬼	xi xie gui
吸血鬼	xi xue gui
前段时间	qian duan shi jian
毕业后	bi ye hou
好孩子	hao hai zi
不合格	bu he ge
买一个	mai yi ge
广泛的	guang fan de
可能就	ke neng jiu
都还没	dou hai mei
纳税人	na shui ren
才不会	cai bu hui
是的是的	shi de shi de
使用者	shi yong zhe
喝多了	he duo le
他喜欢	ta xi huan
吃饭了	chi fan le
和我说	he wo shuo
嗯嗯嗯	en en en
在过去	zai guo qu
无线电	wu xian dian
麦当劳	mai dang lao
被发现	bei fa xian
拒绝了	ju jue le
卫生间	wei sheng jian
理想的	li xiang de
来到了	lai dao le
是用来	shi yong lai
看样子	kan yang zi
然后又	ran hou you
为何要	wei he yao
查尔斯	cha er si
不能说	bu neng shuo
很多东西	hen duo dong xi
去北京	qu bei jing
我问你	wo wen ni
开心就好	kai xin jiu hao
奖学金	jiang xue jin
原来如此	yuan lai ru ci
解释一下	jie shi yi xia
必须得	bi xu dei
还有点	hai you dian
我走了	wo zou le
管理系统	guan li xi tong
前提下	qian ti xia
市盈率	shi ying lv
我其实	wo qi shi
考虑一下	kao lv yi xia
吃晚饭	chi wan fan
想你了	xiang ni le
太冷了	tai leng le
注意力	zhu yi li
小小的	xiao xiao de
那样做	na yang zuo
一些人	yi xie ren
更喜欢	geng xi huan
再说吧	zai shuo ba
集中在	ji zhong zai
不敢相信	bu gan xiang xin
带回来	dai hui lai
什么样	shen me yang
科技有限公司	ke ji you xian gong si
仍然是	reng ran shi
黑眼圈	hei yan quan
下学期	xia xue qi
答应我	da ying wo
现在他	xian zai ta
也只是	ye zhi shi
不锈钢	bu xiu gang
伤不起	shang bu qi
是你吗	shi ni ma
生气了	sheng qi le
都需要	dou xu yao
经济效益	jing ji xiao yi
艾滋病	ai zi bing
华盛顿	hua sheng dun
开始就	kai shi jiu
我把你	wo ba ni
每一个人	mei yi ge ren
建设工程	jian she gong cheng
竞争对手	jing zheng dui shou
办事处	ban shi chu
你是想	ni shi xiang
永远的	yong yuan de
打开了	da kai le
也知道	ye zhi dao
同比增长	tong bi zeng zhang
个性化	ge xing hua
是一位	shi yi wei
才看到	cai kan dao
可持续发展	ke chi xu fa zhan
睡觉的	shui jiao de
全国各地	quan guo ge di
增值税	zeng zhi shui
没想过	mei xiang guo
现在开始	xian zai kai shi
我都想	wo dou xiang
打个电话	da ge dian hua
见过吗	jian guo ma
姑娘们	gu niang men
进出口	jin chu kou
重庆市	chong qing shi
相信自己	xiang xin zi ji
听说过	ting shuo guo
我明白了	wo ming bai le
更容易	geng rong yi
而现在	er xian zai
请你们	qing ni men
合适的	he shi de
也应该	ye ying gai
维生素	wei sheng su
那东西	na dong xi
注册用户	zhu ce yong hu
很幸福	hen xing fu
去世了	qu shi le
没怎么	mei zen me
深深的	shen shen de
是她们	shi ta men
你试试	ni shi shi
一阵子	yi zhen zi
已经没有	yi jing mei you
请点击	qing dian ji
他们想	ta men xiang
都不用	dou bu yong
第三次	di san ci
你会发现	ni hui fa xian
愉快的	yu kuai de
我身边	wo shen bian
吸引了	xi yin le
第四章	di si zhang
怪怪的	guai guai de
为什么是	wei shen me shi
一些东西	yi xie dong xi
当然可以	dang ran ke yi
法律法规	fa lv fa gui
劳动力	lao dong li
所有权	suo you quan
不高兴	bu gao xing
还是没有	hai shi mei you
他可以	ta ke yi
好莱坞	hao lai wu
还是可以	hai shi ke yi
也是一种	ye shi yi zhong
企业文化	qi ye wen hua
也不用	ye bu yong
完蛋了	wan dan le
你不必	ni bu bi
老朋友	lao peng you
我就喜欢	wo jiu xi huan
我的爱	wo de ai
你会不会	ni hui bu hui
那为什么	na wei shen me
可以吃	ke yi chi
数码相机	shu ma xiang ji
我的人生	wo de ren sheng
各单位	ge dan wei
大酒店	da jiu dian
想看看	xiang kan kan
结果是	jie guo shi
但是她	dan shi ta
但由于	dan you yu
工作日	gong zuo ri
制作的	zhi zuo de
制订的	zhi ding de
我的天啊	wo de tian a
有多大	you duo da
吃早餐	chi zao can
跟着我	gen zhe wo
丹尼尔	dan ni er
谢谢了	xie xie le
在后面	zai hou mian
你的眼睛	ni de yan jing
我们先	wo men xian
这世界	zhe shi jie
湖北省	hu bei sheng
浪费了	lang fei le
到家了	dao jia le
是自己	shi zi ji
可以考虑	ke yi kao lv
我回家	wo hui jia
影响到	ying xiang dao
喝醉了	he zui le
回去吧	hui qu ba
行不行	xing bu xing
每天晚上	mei tian wan shang
没有办法	mei you ban fa
一边吃	yi bian chi
免费的	mian fei de
信息服务	xin xi fu wu
好看吗	hao kan ma
太小了	tai xiao le
上个月	shang ge yue
河北省	he bei sheng
路由器	lu you qi
不要把	bu yao ba
公司董事会	gong si dong shi hui
别这么	bie zhe me
喝咖啡	he ka fei
地下室	di xia shi
在我看来	zai wo kan lai
我同意	wo tong yi
引起了	yin qi le
我差点	wo cha dian
联合国	lian he guo
让我看看	rang wo kan kan
你那里	ni na li
希特勒	xi te le
打游戏	da you xi
伊拉克	yi la ke
不介意	bu jie yi
真漂亮	zhen piao liang
不然就	bu ran jiu
想起了	xiang qi le
医疗机构	yi liao ji gou
分别为	fen bie wei
不好吗	bu hao ma
有很大	you hen da
吃饱了	chi bao le
然后你	ran hou ni
高等教育	gao deng jiao yu
执法人员	zhi fa ren yuan
时间为	shi jian wei
不公平	bu gong ping
大家都是	da jia dou shi
一不小心	yi bu xiao xin
日本人	ri ben ren
了不起	liao bu qi
那好吧	na hao ba
累死了	lei si le
回来吧	hui lai ba
准确性	zhun que xing
好看啊	hao kan a
那么晚	na me wan
那是个	na shi ge
在这些	zai zhe xie
监督检查	jian du jian cha
因为没有	yin wei mei you
百分点	bai fen dian
开展了	kai zhan le
有下列	you xia lie
他的名字	ta de ming zi
这张照片	zhe zhang zhao pian
以色列	yi se lie
合同样本	he tong yang ben
我吃了	wo chi le
普通人	pu tong ren
越来越好	yue lai yue hao
不说了	bu shuo le
我一下	wo yi xia
服务中心	fu wu zhong xin
比以前	bi yi qian
可惜了	ke xi le
兄弟们	xiong di men
有没有人	you mei you ren
有本事	you ben shi
国民经济	guo min jing ji
在深圳	zai shen zhen
第三条	di san tiao
很好啊	hen hao a
就像我	jiu xiang wo
王八蛋	wang ba dan
强迫症	qiang po zheng
抓住了	zhua zhu le
也无法	ye wu fa
不睡觉	bu shui jiao
以后再	yi hou zai
做这个	zuo zhe ge
来源于	lai yuan yu
来自于	lai zi yu
还有一些	hai you yi xie
也需要	ye xu yao
无能为力	wu neng wei li
不合适	bu he shi
前男友	qian nan you
让学生	rang xue sheng
我也没有	wo ye mei you
威士忌	wei shi ji
在这边	zai zhe bian
她不会	ta bu hui
国际化	guo ji hua
失踪了	shi zong le
市场价格	shi chang jia ge
开学了	kai xue le
肯定要	ken ding yao
这玩意	zhe wan yi
阶段的	jie duan de
收费标准	shou fei biao zhun
时间里	shi jian li
这件事情	zhe jian shi qing
有的时候	you de shi hou
关心的	guan xin de
发布人	fa bu ren
他觉得	ta jue de
两个字	liang ge zi
那个地方	na ge di fang
太少了	tai shao le
有什么用	you shen me yong
计划生育	ji hua sheng yu
失败的	shi bai de
给我吧	gei wo ba
成立了	cheng li le
各方面	ge fang mian
有什么事	you shen me shi
我会去	wo hui qu
失眠了	shi mian le
这部电影	zhe bu dian ying
内心的	nei xin de
过来的	guo lai de
我妹妹	wo mei mei
她们的	ta men de
医生的	yi sheng de
这些问题	zhe xie wen ti
推出了	tui chu le
不能用	bu neng yong
感兴趣的	gan xing qu de
太热了	tai re le
一切顺利	yi qie shun li
多少次	duo shao ci
在我国	zai wo guo
原因之一	yuan yin zhi yi
我实在	wo shi zai
太久了	tai jiu le
黑龙江	hei long jiang
充分利用	chong fen li yong
德国人	de guo ren
你老婆	ni lao po
其他地方	qi ta di fang
竞争的	jing zheng de
多少人	duo shao ren
第一节	di yi jie
用不着	yong bu zhao
想让你	xiang rang ni
主要内容	zhu yao nei rong
生活方式	sheng huo fang shi
下次再	xia ci zai
非常重要	fei chang zhong yao
太平洋	tai ping yang
这样想	zhe yang xiang
都说了	dou shuo le
有更多的	you geng duo de
托马斯	tuo ma si
原谅你	yuan liang ni
离不开	li bu kai
暴露了	bao lu le
并不能	bing bu neng
我要看	wo yao kan
可以看	ke yi kan
财政部	cai zheng bu
见面了	jian mian le
论坛版主	lun tan ban zhu
非主流	fei zhu liu
用的是	yong de shi
委托人	wei tuo ren
我们发现	wo men fa xian
文件大小	wen jian da xiao
请你吃饭	qing ni chi fan
我就在	wo jiu zai
回到了	hui dao le
就算你	jiu suan ni
本规定	ben gui ding
开玩笑的	kai wan xiao de
在车上	zai che shang
地球上	di qiu shang
把那个	ba na ge
下载地址	xia zai di zhi
在宿舍	zai su she
我的手机	wo de shou ji
经验值	jing yan zhi
回家吧	hui jia ba
就只能	jiu zhi neng
中国共产党	zhong guo gong chan dang
杀了她	sha le ta
交给我	jiao gei wo
天气预报	tian qi yu bao
从现在开始	cong xian zai kai shi
史蒂夫	shi di fu
大规模	da gui mo
国有企业	guo you qi ye
爱上了	ai shang le
看不出	kan bu chu
你说话	ni shuo hua
他肯定	ta ken ding
我不在	wo bu zai
又可以	you ke yi
价值观	jia zhi guan
证明了	zheng ming le
是我国	shi wo guo
原材料	yuan cai liao
拿走了	na zou le
大多数人	da duo shu ren
不能吃	bu neng chi
不要在	bu yao zai
看着他	kan zhe ta
一等奖	yi deng jiang
只是因为	zhi shi yin wei
没有人会	mei you ren hui
回到家	hui dao jia
税务机关	shui wu ji guan
我们希望	wo men xi wang
医疗保险	yi liao bao xian
可以选择	ke yi xuan ze
都必须	dou bi xu
厉害的	li hai de
各项工作	ge xiang gong zuo
所有这些	suo you zhe xie
是唯一	shi wei yi
有关系	you guan xi
购物车	gou wu che
金融机构	jin rong ji gou
信息披露	xin xi pi lu
西红柿	xi hong shi
不属于	bu shu yu
你知不知道	ni zhi bu zhi dao
重新开始	chong xin kai shi
跟别人	gen bie ren
进来了	jin lai le
有名的	you ming de
不要紧	bu yao jin
海淀区	hai dian qu
动物园	dong wu yuan
紧张的	jin zhang de
说一下	shuo yi xia
桌子上	zhuo zi shang
突然觉得	tu ran jue de
多元化	duo yuan hua
都给你	dou gei ni
仅供参考	jin gong can kao
湖南省	hu nan sheng
我想他	wo xiang ta
通知我	tong zhi wo
所有的人	suo you de ren
他总是	ta zong shi
慢慢地	man man de
有东西	you dong xi
说一句	shuo yi ju
商品房	shang pin fang
学会了	xue hui le
要加强	yao jia qiang
要坚持	yao jian chi
不行的	bu xing de
就是有	jiu shi you
只要我	zhi yao wo
也会有	ye hui you
我弟弟	wo di di
坐下来	zuo xia lai
都不要	dou bu yao
的房子	de fang zi
去不了	qu bu liao
一定能	yi ding neng
总公司	zong gong si
见到了	jian dao le
很难受	hen nan shou
使用了	shi yong le
家里人	jia li ren
善良的	shan liang de
那你们	na ni men
你干吗	ni gan ma
不记得了	bu ji de le
是你自己	shi ni zi ji
衣服的	yi fu de
跟她说	gen ta shuo
使用的	shi yong de
好了吗	hao le ma
真的啊	zhen de a
不是真的	bu shi zhen de
没有时间	mei you shi jian
不是这样	bu shi zhe yang
学校里	xue xiao li
在国外	zai guo wai
以为我	yi wei wo
航空公司	hang kong gong si
工作吗	gong zuo ma
加入时间	jia ru shi jian
哇哈哈	wa ha ha
毫无疑问	hao wu yi wen
一般来说	yi ban lai shuo
一半的	yi ban de
生孩子	sheng hai zi
可是他	ke shi ta
也觉得	ye jue de
来晚了	lai wan le
游泳池	you yong chi
半个小时	ban ge xiao shi
以后要	yi hou yao
部分的	bu fen de
精彩的	jing cai de
见不到	jian bu dao
绝大多数	jue da duo shu
马自达	ma zi da
离开我	li kai wo
洗手间	xi shou jian
因为你是	yin wei ni shi
我陪你	wo pei ni
一星期	yi xing qi
建设部	jian she bu
算什么	suan shen me
也很好	ye hen hao
你好啊	ni hao a
美少女	mei shao nv
在他们	zai ta men
咨询电话	zi xun dian hua
带走了	dai zou le
我建议	wo jian yi
没有看到	mei you kan dao
这是因为	zhe shi yin wei
做的事情	zuo de shi qing
去看了	qu kan le
可以了	ke yi le
确定了	que ding le
不去了	bu qu le
能得到	neng de dao
一个女孩	yi ge nv hai
明天就	ming tian jiu
吸引力	xi yin li
只能在	zhi neng zai
第五章	di wu zhang
没意思	mei yi si
有关法律	you guan fa lv
胡萝卜	hu luo bo
我找到了	wo zhao dao le
他死了	ta si le
我不相信	wo bu xiang xin
但不是	dan bu shi
生产线	sheng chan xian
第四条	di si tiao
一年了	yi nian le
我请你	wo qing ni
我跟他	wo gen ta
现实的	xian shi de
不想干	bu xiang gan
第五条	di wu tiao
都应该	dou ying gai
其中有	qi zhong you
培训班	pei xun ban
老太太	lao tai tai
专卖店	zhuan mai dian
我这儿	wo zhe er
制定的	zhi ding de
我承认	wo cheng ren
怎么也	zen me ye
又一个	you yi ge
没有的	mei you de
系统中	xi tong zhong
洗衣机	xi yi ji
真可爱	zhen ke ai
小男孩	xiao nan hai
什么问题	shen me wen ti
就像你	jiu xiang ni
技术人员	ji shu ren yuan
不是我们	bu shi wo men
驾驶员	jia shi yuan
积极地	ji ji de
稳定性	wen ding xing
东西吗	dong xi ma
法官大人	fa guan da ren
克拉克	ke la ke
不下去了	bu xia qu le
打扰了	da rao le
不同意	bu tong yi
那你还	na ni hai
不错哦	bu cuo o
他可能	ta ke neng
打给我	da gei wo
网友评论	wang you ping lun
有能力	you neng li
经营许可证	jing ying xu ke zheng
胡说八道	hu shuo ba dao
有人会	you ren hui
还会有	hai hui you
很舒服	hen shu fu
至少有	zhi shao you
六个月	liu ge yue
当然不是	dang ran bu shi
我和他	wo he ta
小龙虾	xiao long xia
这个故事	zhe ge gu shi
很适合	hen shi he
公安局	gong an ju
太难了	tai nan le
不容易啊	bu rong yi a
构成犯罪	gou cheng fan zui
受伤的	shou shang de
似乎是	si hu shi
好心情	hao xin qing
这里面	zhe li mian
好日子	hao ri zi
省政府	sheng zheng fu
另一边	ling yi bian
这一切都	zhe yi qie dou
路易斯	lu yi si
职业教育	zhi ye jiao yu
不是在	bu shi zai
考完了	kao wan le
总是在	zong shi zai
还是得	hai shi dei
研究院	yan jiu yuan
特别好	te bie hao
布莱恩	bu lai en
你们也	ni men ye
给你打电话	gei ni da dian hua
这条路	zhe tiao lu
两小时	liang xiao shi
你说呢	ni shuo ne
好意思	hao yi si
合伙人	he huo ren
从业人员	cong ye ren yuan
我在这	wo zai zhe
两年前	liang nian qian
印花税	yin hua shui
恐怖分子	kong bu fen zi
这年头	zhe nian tou
不要脸	bu yao lian
专业化	zhuan ye hua
适合你	shi he ni
一首歌	yi shou ge
其实你	qi shi ni
然后呢	ran hou ne
看看吧	kan kan ba
应该可以	ying gai ke yi
综合性	zong he xing
不支持	bu zhi chi
工作者	gong zuo zhe
这方面的	zhe fang mian de
好样的	hao yang de
五月天	wu yue tian
你的头	ni de tou
几乎是	ji hu shi
成立于	cheng li yu
向我们	xiang wo men
高尔夫	gao er fu
睡一觉	shui yi jiao
我怎么会	wo zen me hui
这是怎么回事	zhe shi zen me hui shi
你只要	ni zhi yao
我不信	wo bu xin
要小心	yao xiao xin
搞清楚	gao qing chu
监狱里	jian yu li
说明书	shuo ming shu
很多事	hen duo shi
继续努力	ji xu nu li
叫什么名字	jiao shen me ming zi
吃午饭	chi wu fan
第一位	di yi wei
第二节	di er jie
请吃饭	qing chi fan
平方公里	ping fang gong li
笔记本电脑	bi ji ben dian nao
那么我	na me wo
艺术的	yi shu de
为企业	wei qi ye
工作地点	gong zuo di dian
在你们	zai ni men
不打算	bu da suan
睡不着了	shui bu zhao le
第六条	di liu tiao
生产力	sheng chan li
是什么鬼	shi shen me gui
没听过	mei ting guo
朝阳区	chao yang qu
欢迎来	huan ying lai
我不觉得	wo bu jue de
原作者	yuan zuo zhe
不满意	bu man yi
性价比	xing jia bi
做出了	zuo chu le
买衣服	mai yi fu
生产经营	sheng chan jing ying
你们都是	ni men dou shi
谋杀案	mou sha an
知名度	zhi ming du
和你在一起	he ni zai yi qi
展览会	zhan lan hui
知道是	zhi dao shi
烦死了	fan si le
说起来	shuo qi lai
都是为了	dou shi wei le
姐姐的	jie jie de
很有意思	hen you yi si
企业管理	qi ye guan li
产业化	chan ye hua
总会有	zong hui you
做一些	zuo yi xie
小清新	xiao qing xin
都不行	dou bu xing
没有关系	mei you guan xi
这么厉害	zhe me li hai
该怎么	gai zen me
是目前	shi mu qian
起床了	qi chuang le
不安全	bu an quan
上去了	shang qu le
我送你	wo song ni
好男人	hao nan ren
也不行	ye bu xing
再回来	zai hui lai
让我去	rang wo qu
更何况	geng he kuang
我买的	wo mai de
没兴趣	mei xing qu
默默的	mo mo de
请选择	qing xuan ze
干得好	gan de hao
不起来	bu qi lai
民营企业	min ying qi ye
改革开放	gai ge kai fang
美好的	mei hao de
这个女人	zhe ge nv ren
一个孩子	yi ge hai zi
瘦下来	shou xia lai
在使用	zai shi yong
一无所知	yi wu suo zhi
奥运会	ao yun hui
运行平台	yun xing ping tai
较好的	jiao hao de
给了你	gei le ni
大家都在	da jia dou zai
很多次	hen duo ci
换一个	huan yi ge
付出代价	fu chu dai jia
双胞胎	shuang bao tai
我把它	wo ba ta
爱丽丝	ai li si
在公司	zai gong si
好可怜	hao ke lian
第七条	di qi tiao
满满的	man man de
什么事情	shen me shi qing
考完试	kao wan shi
这正是	zhe zheng shi
都无法	dou wu fa
制造商	zhi zao shang
那句话	na ju hua
是好事	shi hao shi
你倒是	ni dao shi
超过了	chao guo le
中华民族	zhong hua min zu
我没法	wo mei fa
除此之外	chu ci zhi wai
规范化	gui fan hua
第八条	di ba tiao
不影响	bu ying xiang
一如既往	yi ru ji wang
安东尼	an dong ni
这个吗	zhe ge ma
艺术品	yi shu pin
心理学	xin li xue
说得好	shuo de hao
哦哦哦	o o o
看他们	kan ta men
在她的	zai ta de
比较喜欢	bi jiao xi huan
传染病	chuan ran bing
抱抱你	bao bao ni
性生活	xing sheng huo
结合起来	jie he qi lai
这么长	zhe me chang
我回来了	wo hui lai le
第三方	di san fang
喜欢她	xi huan ta
有三个	you san ge
这样才能	zhe yang cai neng
介绍一下	jie shao yi xia
服务业	fu wu ye
不知不觉	bu zhi bu jue
我没说	wo mei shuo
没去过	mei qu guo
不说话	bu shuo hua
不过现在	bu guo xian zai
行政处罚	xing zheng chu fa
成年人	cheng nian ren
独一无二	du yi wu er
控制器	kong zhi qi
迫不及待	po bu ji dai
但没有	dan mei you
哇哇哇	wa wa wa
在我面前	zai wo mian qian
天然气	tian ran qi
劳动保障	lao dong bao zhang
很幸运	hen xing yun
这种话	zhe zhong hua
很生气	hen sheng qi
人事部	ren shi bu
不要去	bu yao qu
没有必要	mei you bi yao
市场营销	shi chang ying xiao
满意地	man yi de
是因为你	shi yin wei ni
出一个	chu yi ge
生态环境	sheng tai huan jing
为一体	wei yi ti
为何不	wei he bu
我没办法	wo mei ban fa
为了我	wei le wo
下雨天	xia yu tian
那一刻	na yi ke
不可思议	bu ke si yi
最重要的是	zui zhong yao de shi
不在家	bu zai jia
担心的	dan xin de
第九条	di jiu tiao
从小就	cong xiao jiu
今天才	jin tian cai
方法是	fang fa shi
我想看	wo xiang kan
一起走	yi qi zou
看到你了	kan dao ni le
管理制度	guan li zhi du
就为了	jiu wei le
与发展	yu fa zhan
与管理	yu guan li
你明白	ni ming bai
你们就	ni men jiu
领导人	ling dao ren
深刻的	shen ke de
我知道的	wo zhi dao de
不然我	bu ran wo
牛仔裤	niu zai ku
努力的	nu li de
这一个	zhe yi ge
我了解	wo liao jie
做自己	zuo zi ji
老虎机	lao hu ji
你叫我	ni jiao wo
接收了	jie shou le
大城市	da cheng shi
能做到	neng zuo dao
发达国家	fa da guo jia
敢不敢	gan bu gan
第七张	di qi zhang
但我知道	dan wo zhi dao
多功能	duo gong neng
一直都在	yi zhi dou zai
同志们	tong zhi men
听说了	ting shuo le
详细说明	xiang xi shuo ming
我得走了	wo dei zou le
上一次	shang yi ci
是的呀	shi de ya
这里就	zhe li jiu
注册表	zhu ce biao
做好了	zuo hao le
生活的	sheng huo de
崩溃了	beng kui le
肚子里	du zi li
要什么	yao shen me
这个游戏	zhe ge you xi
使用着	shi yong zhe
很久以前	hen jiu yi qian
我们宿舍	wo men su she
快速发展	kuai su fa zhan
星期四	xing qi si
最讨厌	zui tao yan
快给我	kuai gei wo
是不可能	shi bu ke neng
大不了	da bu liao
为您提供	wei nin ti gong
这是真的	zhe shi zhen de
你的钱	ni de qian
他们将	ta men jiang
我那天	wo na tian
你昨天	ni zuo tian
太高了	tai gao le
难不成	nan bu cheng
会影响	hui ying xiang
看到过	kan dao guo
躺在床上	tang zai chuang shang
在我身上	zai wo shen shang
充分的	chong fen de
经济学	jing ji xue
来北京	lai bei jing
那个男人	na ge nan ren
很多时候	hen duo shi hou
全社会	quan she hui
这方面	zhe fang mian
一直没有	yi zhi mei you
邓小平理论	deng xiao ping li lun
他们俩	ta men lia
曾经是	ceng jing shi
有那么多	you na me duo
与中国	yu zhong guo
时不时	shi bu shi
脖子上	bo zi shang
应该也	ying gai ye
看得出来	kan de chu lai
做好准备	zuo hao zhun bei
我也知道	wo ye zhi dao
有些事情	you xie shi qing
他们自己	ta men zi ji
怎么办呢	zen me ban ne
所需要的	suo xu yao de
就是这样的	jiu shi zhe yang de
我害怕	wo hai pa
一点儿	yi dian er
但是有	dan shi you
就完了	jiu wan le
庞大的	pang da de
武汉市	wu han shi
国产软件	guo chan ruan jian
已经不是	yi jing bu shi
被别人	bei bie ren
我就把	wo jiu ba
水资源	shui zi yuan
推荐使用	tui jian shi yong
不回来	bu hui lai
看了看	kan le kan
两分钟	liang fen zhong
那种人	na zhong ren
比上年	bi shang nian
走出去	zou chu qu
然后他	ran hou ta
反映了	fan ying le
心情好	xin qing hao
去哪里了	qu na li le
副主席	fu zhu xi
教育局	jiao yu ju
申请表	shen qing biao
很糟糕	hen zao gao
叫他们	jiao ta men
是一款	shi yi kuan
在街上	zai jie shang
劳动合同	lao dong he tong
我的眼睛	wo de yan jing
应用于	ying yong yu
各种各样	ge zhong ge yang
有办法	you ban fa
非常喜欢	fei chang xi huan
回答我	hui da wo
厦门市	xia men shi
大姨妈	da yi ma
世界里	shi jie li
我去看看	wo qu kan kan
不想去	bu xiang qu
口袋里	kou dai li
好久没有	hao jiu mei you
好几年	hao ji nian
涉及到	she ji dao
一想到	yi xiang dao
一起吃饭	yi qi chi fan
我哪里	wo na li
啥意思	sha yi si
受不了了	shou bu liao le
开心啊	kai xin a
搞什么	gao shen me
你心里	ni xin li
太厉害了	tai li hai le
江西省	jiang xi sheng
发布者	fa bu zhe
究竟是	jiu jing shi
莫斯科	mo si ke
为基础	wei ji chu
农民房	nong min fang
以至于	yi zhi yu
坐飞机	zuo fei ji
马来西亚	ma lai xi ya
他们没有	ta men mei you
这种方式	zhe zhong fang shi
又一次	you yi ci
本命年	ben ming nian
正准备	zheng zhun bei
在现场	zai xian chang
秘书长	mi shu zhang
还行吧	hai xing ba
藏起来	cang qi lai
记得你	ji de ni
就在这	jiu zai zhe
抛弃了	pao qi le
第十条	di shi tiao
上课了	shang ke le
注册码	zhu ce ma
喜欢上	xi huan shang
坚持住	jian chi zhu
我为你	wo wei ni
您的位置	nin de wei zhi
要我们	yao wo men
个人意见	ge ren yi jian
表现的	biao xian de
他应该	ta ying gai
怎么样啊	zen me yang a
商业银行	shang ye yin hang
请给我	qing gei wo
杭州市	hang zhou shi
丈夫的	zhang fu de
法定代表人	fa ding dai biao ren
夜猫子	ye mao zi
你为啥	ni wei sha
以上学历	yi shang xue li
我并没有	wo bing mei you
固定的	gu ding de
等我回来	deng wo hui lai
发短信	fa duan xin
马赛克	ma sai ke
造成的	zao cheng de
去找他	qu zhao ta
很多事情	hen duo shi qing
不在了	bu zai le
史密斯	shi mi si
很聪明	hen cong ming
你又不是	ni you bu shi
单纯的	dan chun de
看什么	kan shen me
真羡慕	zhen xian mu
研讨会	yan tao hui
好好吃	hao hao chi
按规定	an gui ding
勇敢的	yong gan de
多好啊	duo hao a
太贵了	tai gui le
我们都要	wo men dou yao
不稳定	bu wen ding
请填写	qing tian xie
住的地方	zhu de di fang
优惠价	you hui jia
我现在就	wo xian zai jiu
这事儿	zhe shi er
晒太阳	shai tai yang
到底是什么	dao di shi shen me
科学发展观	ke xue fa zhan guan
我大概	wo da gai
因为这是	yin wei zhe shi
我哥哥	wo ge ge
我过去	wo guo qu
大街上	da jie shang
不是很好	bu shi hen hao
这么帅	zhe me shuai
为核心	wei he xin
在没有	zai mei you
信息内容	xin xi nei rong
软件大小	ruan jian da xiao
我的东西	wo de dong xi
我是真的	wo shi zhen de
不至于	bu zhi yu
去的时候	qu de shi hou
未成年	wei cheng nian
会得到	hui de dao
在南京	zai nan jing
我得去	wo de qu
是不是你	shi bu shi ni
穿衣服	chuan yi fu
确实有	que shi you
是人类	shi ren lei
英国人	ying guo ren
给我看看	gei wo kan kan
我几乎	wo ji hu
自定义	zi ding yi
我就没	wo jiu mei
不会被	bu hui bei
工业化	gong ye hua
无底线	wu di xian
去你的	qu ni de
弄清楚	nong qing chu
给你个	gei ni ge
肯德基	ken de ji
不那么	bu na me
有人要	you ren yao
恐怖的	kong bu de
往往是	wang wang shi
没有问题	mei you wen ti
该软件	gai ruan jian
联邦调查局	lian bang diao cha ju
杀人犯	sha ren fan
淡淡的	dan dan de
质量管理	zhi liang guan li
最起码	zui qi ma
已经有了	yi jing you le
再来一次	zai lai yi ci
暂时没有	zan shi mei you
侵犯版权	qin fan ban quan
在这样的	zai zhe yang de
约起来	yue qi lai
免费软件	mian fei ruan jian
洗衣服	xi yi fu
在这种情况下	zai zhe zhong qing kuang xia
上一个	shang yi ge
主办单位	zhu ban dan wei
那个家伙	na ge jia huo
多长时间	duo chang shi jian
我从未	wo cong wei
新农村建设	xin nong cun jian she
的角色	de jue se
像我一样	xiang wo yi yang
我再也	wo zai ye
你就要	ni jiu yao
在你身上	zai ni shen shang
到哪里	dao na li
是一件	shi yi jian
第一批	di yi pi
要是有	yao shi you
早日康复	zao ri kang fu
就回来了	jiu hui lai le
会有人	hui you ren
我只想说	wo zhi xiang shuo
你要去	ni yao qu
一天到晚	yi tian dao wan
成都市	cheng du shi
博览会	bo lan hui
这样的事	zhe yang de shi
来了吗	lai le ma
市场占有率	shi chang zhan you lv
去的地方	qu de di fang
建立在	jian li zai
我怀疑	wo huai yi
这几年	zhe ji nian
什么呀	shen me ya
组委会	zu wei hui
要继续	yao ji xu
详细介绍	xiang xi jie shao
已经到了	yi jing dao le
神圣的	shen sheng de
发生过	fa sheng guo
星巴克	xing ba ke
不合理	bu he li
工作时间	gong zuo shi jian
没多久	mei duo jiu
掌握了	zhang wo le
你的手机	ni de shou ji
说清楚	shuo qing chu
搞定了	gao ding le
这么好看	zhe me hao kan
来看你	lai kan ni
你错了	ni cuo le
看到这个	kan dao zhe ge
做不了	zuo bu liao
屋子里	wu zi li
成千上万	cheng qian shang wan
老板娘	lao ban niang
第十一条	di shi yi tiao
我会给你	wo hui gei ni
专业技术	zhuan ye ji shu
非常的	fei chang de
陪审团	pei shen tuan
现在还在	xian zai hai zai
买不到	mai bu dao
显然是	xian ran shi
要来了	yao lai le
要自己	yao zi ji
大中小	da zhong xiao
开心点	kai xin dian
中国企业	zhong guo qi ye
最后一天	zui hou yi tian
建立起	jian li qi
别紧张	bie jin zhang
虚拟主机	xu ni zhu ji
看见我	kan jian wo
任何事情	ren he shi qing
可靠的	ke kao de
无数次	wu shu ci
这个家伙	zhe ge jia huo
不愧是	bu kui shi
看不起	kan bu qi
不是啦	bu shi la
我们开始	wo men kai shi
该如何	gai ru he
开始吧	kai shi ba
穿裙子	chuan qun zi
女人的	nv ren de
疾病的	ji bing de
该企业	gai qi ye
不给我	bu gei wo
设计得	she ji de
这个嘛	zhe ge ma
女主角	nv zhu jue
都没有了	dou mei you le
我等你	wo deng ni
公司简介	gong si jian jie
突然间	tu ran jian
惊人的	jing ren de
我的头	wo de tou
这样会	zhe yang hui
素质教育	su zhi jiao yu
开心吗	kai xin ma
还给你	huan gei ni
没注意	mei zhu yi
那小子	na xiao zi
没有被	mei you bei
我去拿	wo qu na
到目前为止	dao mu qian wei zhi
混凝土	hun ning tu
几年了	ji nian le
太忙了	tai mang le
代理人	dai li ren
共享版	gong xiang ban
所以现在	suo yi xian zai
房地产开发	fang di chan kai fa
换衣服	huan yi fu
好可怕	hao ke pa
我是不会	wo shi bu hui
记住了	ji zhu le
瑟瑟发抖	se se fa dou
显示屏	xian shi ping
管理机构	guan li ji gou
东北人	dong bei ren
没机会	mei ji hui
现在有	xian zai you
太过分了	tai guo fen le
就死了	jiu si le
每天都有	mei tian dou you
打交道	da jiao dao
自己喜欢	zi ji xi huan
南方人	nan fang ren
真的没有	zhen de mei you
我也好	wo ye hao
搞不好	gao bu hao
恢复了	hui fu le
明天见	ming tian jian
介绍给	jie shao gei
薛之谦	xue zhi qian
另一个人	ling yi ge ren
菲利普	fei li pu
星期三	xing qi san
有期徒刑	you qi tu xing
那是你的	na shi ni de
招商引资	zhao shang yin zi
都开始	dou kai shi
一本书	yi ben shu
想和你	xiang he ni
体育馆	ti yu guan
是我自己	shi wo zi ji
是的啊	shi de a
奥斯卡	ao si ka
第六章	di liu zhang
人民群众	ren min qun zhong
业内人士	ye nei ren shi
赞一个	zan yi ge
医疗器械	yi liao qi xie
幸福啊	xing fu a
你觉得呢	ni jue de ne
商务部	shang wu bu
好像在	hao xiang zai
坚强的	jian qiang de
爱尔兰	ai er lan
是真的吗	shi zhen de ma
本单位	ben dan wei
相关文章	xiang guan wen zhang
我不介意	wo bu jie yi
今天又	jin tian you
男人的	nan ren de
共和国	gong he guo
我们还要	wo men hai yao
可根据	ke gen ju
第十二条	di shi er tiao
搞错了	gao cuo le
格式的	ge shi de
点击次数	dian ji ci shu
帮帮我	bang bang wo
来得及	lai de ji
每天都要	mei tian dou yao
我们这个	wo men zhe ge
系列产品	xi lie chan pin
以及其他	yi ji qi ta
更好看	geng hao kan
把东西	ba dong xi
是世界上	shi shi jie shang
在日本	zai ri ben
对学生	dui xue sheng
冷静下来	leng jing xia lai
销售额	xiao shou e
东南亚	dong nan ya
但是要	dan shi yao
来不及了	lai bu ji le
阿根廷	a gen ting
政府采购	zheng fu cai gou
理查德	li cha de
会议室	hui yi shi
准备的	zhun bei de
在干嘛	zai gan ma
是有点	shi you dian
辽宁省	liao ning sheng
玩得开心	wan de kai xin
有朋友	you peng you
不行吗	bu xing ma
搞不懂	gao bu dong
他们家	ta men jia
整个世界	zheng ge shi jie
被评为	bei ping wei
过段时间	guo duan shi jian
你帮我	ni bang wo
照顾好	zhao gu hao
闭上眼睛	bi shang yan jing
在旁边	zai pang bian
你的东西	ni de dong xi
而且在	er qie zai
以人为本	yi ren wei ben
不接受	bu jie shou
还有没有	hai you mei you
被害人	bei hai ren
教育教学	jiao yu jiao xue
清华大学	qing hua da xue
收音机	shou yin ji
电视机	dian shi ji
一下午	yi xia wu
我要走了	wo yao zou le
我还会	wo hai hui
基金会	ji jin hui
工商行政管理	gong shang xing zheng guan li
标准和	biao zhun he
所以是	suo yi shi
明天下午	ming tian xia wu
健康发展	jian kang fa zhan
就回来	jiu hui lai
三等奖	san deng jiang
把事情	ba shi qing
为大家	wei da jia
可以理解	ke yi li jie
照顾你	zhao gu ni
共产党	gong chan dang
爱的人	ai de ren
万元以上	wan yuan yi shang
今天有	jin tian you
有多少人	you duo shao ren
下班了	xia ban le
每一位	mei yi wei
顺其自然	shun qi zi ran
少数民族	shao shu min zu
出事了	chu shi le
可能不	ke neng bu
法学院	fa xue yuan
很有可能	hen you ke neng
整个人	zheng ge ren
又不能	you bu neng
有点小	you dian xiao
应该能	ying gai neng
对话框	dui hua kuang
彼此的	bi ci de
还是自己	hai shi zi ji
法兰克	fa lan ke
已经把	yi jing ba
才回来	cai hui lai
在进行	zai jin xing
方便的	fang bian de
做些什么	zuo xie shen me
麻辣烫	ma la tang
领导下	ling dao xia
这会儿	zhe hui er
我怕你	wo pa ni
刚刚好	gang gang hao
经营管理	jing ying guan li
二等奖	er deng jiang
伴随着	ban sui zhe
高中生	gao zhong sheng
我离开	wo li kai
告诉大家	gao su da jia
不过我们	bu guo wo men
杀死了	sha si le
谢天谢地	xie tian xie di
国有资产	guo you zi chan
怎么没有	zen me mei you
最大限度	zui da xian du
世界末日	shi jie mo ri
这几个	zhe ji ge
转移到	zhuan yi dao
你在哪儿	ni zai na er
几乎没有	ji hu mei you
都很好	dou hen hao
最爱的	zui ai de
可以看出	ke yi kan chu
有好处	you hao chu
你了解	ni liao jie
太早了	tai zao le
有限的	you xian de
立方米	li fang mi
下半年	xia ban nian
服务热线	fu wu re xian
最适合	zui shi he
你不在	ni bu zai
使我们	shi wo men
某个人	mou ge ren
没人知道	mei ren zhi dao
在杭州	zai hang zhou
表达的	biao da de
摩托罗拉	mo tuo luo la
第十三条	di shi san tiao
讲道理	jiang dao li
可以实现	ke yi shi xian
可以根据	ke yi gen ju
带回家	dai hui jia
哥们儿	ge men er
网络游戏	wang luo you xi
申请书	shen qing shu
我也爱你	wo ye ai ni
还没开始	hai mei kai shi
睡觉吧	shui jiao ba
不理解	bu li jie
起不来	qi bu lai
我不用	wo bu yong
会议上	hui yi shang
很显然	hen xian ran
才不是	cai bu shi
好起来	hao qi lai
需要有	xu yao you
布鲁斯	bu lu si
领导者	ling dao zhe
回复日期	hui fu ri qi
都不错	dou bu cuo
放不下	fang bu xia
过不去	guo bu qu
很严重	hen yan zhong
我下午	wo xia wu
能看见	neng kan jian
商品价格	shang pin jia ge
怎么都	zen me dou
难以置信	nan yi zhi xin
如果真的	ru guo zhen de
本站原创	ben zhan yuan chuang
我的父亲	wo de fu qin
高跟鞋	gao gen xie
回来啊	hui lai a
长得像	zhang de xiang
小宝贝	xiao bao bei
迷人的	mi ren de
辅导员	fu dao yuan
默默地	mo mo de
相结合的	xiang jie he de
记得我	ji de wo
吃起来	chi qi lai
谢谢大家	xie xie da jia
这将是	zhe jiang shi
发展到	fa zhan dao
我的身体	wo de shen ti
我找不到	wo zhao bu dao
你的腿	ni de tui
用手机	yong shou ji
任何地方	ren he di fang
在市场	zai shi chang
走出来	zou chu lai
待会儿	dai hui er
没有钱	mei you qian
高兴的	gao xing de
促进了	cu jin le
不能下载	bu neng xia zai
工程建设	gong cheng jian she
这份工作	zhe fen gong zuo
我还记得	wo hai ji de
那么远	na me yuan
很辛苦	hen xin ku
异地恋	yi di lian
十二月	shi er yue
其实也	qi shi ye
不好玩	bu hao wan
新世纪	xin shi ji
有的是	you de shi
职业道德	zhi ye dao de
笑死了	xiao si le
受害人	shou hai ren
做得好	zuo de hao
觉得好	jue de hao
我明明	wo ming ming
在重庆	zai chong qing
第十四条	di shi si tiao
应用的	ying yong de
快一点	kuai yi dian
的手机	de shou ji
工作日内	gong zuo ri nei
想象力	xiang xiang li
求职者	qiu zhi zhe
干嘛呢	gan ma ne
救护车	jiu hu che
啦啦啦啦	la la la la
与社会	yu she hui
怎么办啊	zen me ban a
希望有	xi wang you
认为自己	ren wei zi ji
培养学生	pei yang xue sheng
可能因	ke neng yin
我饿了	wo e le
就一个	jiu yi ge
需要帮助	xu yao bang zhu
社会保险	she hui bao xian
绝对不是	jue dui bu shi
另一半	ling yi ban
并不代表	bing bu dai biao
坐火车	zuo huo che
比较大	bi jiao da
到哪里去	dao na li qu
安排了	an pai le
完成后	wan cheng hou
打扰你	da rao ni
注册商标	zhu ce shang biao
年度报告	nian du bao gao
被他们	bei ta men
你也在	ni ye zai
可以向	ke yi xiang
与众不同	yu zhong bu tong
居然是	ju ran shi
副作用	fu zuo yong
摄影机	she ying ji
老司机	lao si ji
可以使	ke yi shi
清楚的	qing chu de
理事会	li shi hui
听上去	ting shang qu
说话吗	shuo hua ma
项目管理	xiang mu guan li
个人观点	ge ren guan dian
要认真	yao ren zhen
宝宝的	bao bao de
打错了	da cuo le
行政管理	xing zheng guan li
一群人	yi qun ren
实践中	shi jian zhong
好好珍惜	hao hao zhen xi
你跟他	ni gen ta
下辈子	xia bei zi
她就是	ta jiu shi
他就会	ta jiu hui
中情局	zhong qing ju
一直使用	yi zhi shi yong
热死了	re si le
问题吗	wen ti ma
都给我	dou gei wo
哎呀呀	ai ya ya
游戏中	you xi zhong
我生日	wo sheng ri
看清楚	kan qing chu
进来吧	jin lai ba
我的腿	wo de tui
十二点	shi er dian
都差不多	dou cha bu duo
那一个	na yi ge
到他了	dao ta le
很痛苦	hen tong ku
我们大家	wo men da jia
几十年	ji shi nian
只是你	zhi shi ni
发展规划	fa zhan gui hua
想成为	xiang cheng wei
特点是	te dian shi
可靠性	ke kao xing
电影里	dian ying li
这部分	zhe bu fen
贯彻落实	guan che luo shi
肮脏的	ang zang de
当一个	dang yi ge
不动了	bu dong le
无处不在	wu chu bu zai
像我们	xiang wo men
某些人	mou xie ren
没看出来	mei kan chu lai
我想让你	wo xiang rang ni
再就业	zai jiu ye
试一下	shi yi xia
指导下	zhi dao xia
相对于	xiang dui yu
吓死我了	xia si wo le
好玩吗	hao wan ma
糖尿病	tang niao bing
护肤品	hu fu pin
难得的	nan de de
有需要	you xu yao
依法追究刑事责任	yi fa zhui jiu xing shi ze ren
不是他	bu shi ta
一块儿	yi kuai er
再给我	zai gei wo
对你说	dui ni shuo
有哪些	you na xie
详细资料	xiang xi zi liao
义务教育	yi wu jiao yu
写论文	xie lun wen
有信心	you xin xin
交给你	jiao gei ni
北京大学	bei jing da xue
就看到	jiu kan dao
专业生产	zhuan ye sheng chan
我做不到	wo zuo bu dao
只要能	zhi yao neng
看看他	kan kan ta
做点什么	zuo dian shen me
有一位	you yi wei
要成为	yao cheng wei
采取了	cai qu le
名字叫	ming zi jiao
英格兰	ying ge lan
知道什么	zhi dao shen me
正常人	zheng chang ren
不会啊	bu hui a
我哪有	wo na you
需要什么	xu yao shen me
为中心	wei zhong xin
第十五条	di shi wu tiao
没时间了	mei shi jian le
那会儿	na hui er
感谢您	gan xie nin
地方政府	di fang zheng fu
并通过	bing tong guo
关系到	guan xi dao
克莱尔	ke lai er
批发价	pi fa jia
请告诉我	qing gao su wo
参议员	can yi yuan
我懂了	wo dong le
要开始	yao kai shi
减少了	jian shao le
再看看	zai kan kan
全部都	quan bu dou
很长时间	hen chang shi jian
蛮好的	man hao de
无法下载	wu fa xia zai
依然是	yi ran shi
四个人	si ge ren
不好了	bu hao le
真高兴	zhen gao xing
我女朋友	wo nv peng you
把你们	ba ni men
我我我	wo wo wo
那样的话	na yang de hua
明天晚上	ming tian wan shang
就是把	jiu shi ba
搬完了	ban wan le
转化为	zhuan hua wei
二手房	er shou fang
小公主	xiao gong zhu
一些事情	yi xie shi qing
等内容	deng nei rong
运动会	yun dong hui
发布了	fa bu le
可以使用	ke yi shi yong
大力发展	da li fa zhan
山西省	shan xi sheng
这房子	zhe fang zi
那么就	na me jiu
爱德华	ai de hua
我答应	wo da ying
南京市	nan jing shi
怕什么	pa shen me
为你们	wei ni men
看过了	kan guo le
在地上	zai di shang
等等我	deng deng wo
没有底	mei you di
为客户	wei ke hu
城市规划	cheng shi gui hua
最后还是	zui hou hai shi
生活费	sheng huo fei
是不是真的	shi bu shi zhen de
这么小	zhe me xiao
祝你生日快乐	zhu ni sheng ri kuai le
再也不会	zai ye bu hui
有你的	you ni de
行政执法	xing zheng zhi fa
很好玩	hen hao wan
不要了	bu yao le
无聊的	wu liao de
一个月了	yi ge yue le
提示信息	ti shi xin xi
这世上	zhe shi shang
在努力	zai nu li
你哥哥	ni ge ge
就去了	jiu qu le
事务所	shi wu suo
欢迎大家	huan ying da jia
企业名称	qi ye ming cheng
两年了	liang nian le
副局长	fu ju zhang
所以你们	suo yi ni men
全过程	quan guo cheng
通常是	tong chang shi
为什么呢	wei shen me ne
爱自己	ai zi ji
都木有	dou mu you
大学城	da xue cheng
真的很好	zhen de hen hao
信息中心	xin xi zhong xin
叫我们	jiao wo men
看不清	kan bu qing
研究员	yan jiu yuan
出发了	chu fa le
慢慢的	man man de
工作时	gong zuo shi
破坏了	po huai le
所提供	suo ti gong
比不上	bi bu shang
不用谢	bu yong xie
去看电影	qu kan dian ying
有其他	you qi ta
在国际	zai guo ji
生日礼物	sheng ri li wu
二十年	er shi nian
有计划	you ji hua
她觉得	ta jue de
可以在	ke yi zai
输入法	shu ru fa
出来吧	chu lai ba
就需要	jiu xu yao
心目中	xin mu zhong
她喜欢	ta xi huan
不上班	bu shang ban
主营产品	zhu ying chan pin
我的妻子	wo de qi zi
这样吗	zhe yang ma
吃不到	chi bu dao
行业协会	hang ye xie hui
有两种	you liang zhong
在心里	zai xin li
看着她	kan zhe ta
注册资本	zhu ce zi ben
你怎么样	ni zen me yang
骄傲的	jiao ao de
就结束了	jiu jie shu le
答应了	da ying le
国际市场	guo ji shi chang
感受一下	gan shou yi xia
十年前	shi nian qian
由国务院	you guo wu yuan
能够在	neng gou zai
不得超过	bu de chao guo
常务委员会	chang wu wei yuan hui
能成为	neng cheng wei
是否能	shi fou neng
打破了	da po le
太阳能	tai yang neng
节假日	jie jia ri
经营范围	jing ying fan wei
指导思想	zhi dao si xiang
要走了	yao zou le
肯定不是	ken ding bu shi
电子邮箱	dian zi you xiang
那几个	na ji ge
不包括	bu bao kuo
第二张	di er zhang
交换机	jiao huan ji
在我家	zai wo jia
升一下级	sheng yi xia ji
等我回去	deng wo hui qu
怎样才能	zen yang cai neng
满足了	man zu le
发出来	fa chu lai
在未来	zai wei lai
实事求是	shi shi qiu shi
太帅了	tai shuai le
只有一点	zhi you yi dian
看到她	kan dao ta
因为要	yin wei yao
死定了	si ding le
发给你	fa gei ni
充电器	chong dian qi
相关部门	xiang guan bu men
星期二	xing qi er
不久前	bu jiu qian
你放心	ni fang xin
第三节	di san jie
不要钱	bu yao qian
子公司	zi gong si
一点也	yi dian ye
财务管理	cai wu guan li
学生们	xue sheng men
永远都是	yong yuan dou shi
降低了	jiang di le
很特别	hen te bie
女汉子	nv han zi
使他们	shi ta men
难过的	nan guo de
在别人	zai bie ren
来参加	lai can jia
说一声	shuo yi sheng
你没事	ni mei shi
丹尼斯	dan ni si
我们只有	wo men zhi you
可不能	ke bu neng
带我飞	dai wo fei
这个表情	zhe ge biao qing
在香港	zai xiang gang
还有些	hai you xie
优惠政策	you hui zheng ce
人才市场	ren cai shi chang
行政复议	xing zheng fu yi
这么多的	zhe me duo de
心脏病	xin zang bing
当然会	dang ran hui
陕西省	shan xi sheng
动画片	dong hua pian
再这样	zai zhe yang
中共中央	zhong gong zhong yang
挺喜欢	ting xi huan
没有用	mei you yong
把那些	ba na xie
有很多人	you hen duo ren
我早上	wo zao shang
会更好	hui geng hao
必要时	bi yao shi
我只会	wo zhi hui
敌人的	di ren de
付款方式	fu kuan fang shi
副书记	fu shu ji
哪去了	na qu le
体会到	ti hui dao
到这儿	dao zhe er
掉下来	diao xia lai
工业区	gong ye qu
看一看	kan yi kan
早睡早起	zao shui zao qi
应该去	ying gai qu
成功地	cheng gong de
吃早饭	chi zao fan
参与了	can yu le
没有呢	mei you ne
我也能	wo ye neng
再尝试	zai chang shi
再给你	zai gei ni
过日子	guo ri zi
相关评论	xiang guan ping lun
国家规定	guo jia gui ding
同意了	tong yi le
新华网	xin hua wang
英特尔	ying te er
坚持下去	jian chi xia qu
你身边	ni shen bian
不少于	bu shao yu
请注明	qing zhu ming
一些事	yi xie shi
在整个	zai zheng ge
本报讯	ben bao xun
我的宝贝	wo de bao bei
闻起来	wen qi lai
可卡因	ke ka yin
注意休息	zhu yi xiu xi
工艺品	gong yi pin
很讨厌	hen tao yan
是它们	shi ta men
戴眼镜	dai yan jing
过来吧	guo lai ba
毕业于	bi ye yu
云南省	yun nan sheng
从没见过	cong mei jian guo
过程中的	guo cheng zhong de
前一天	qian yi tian
所有人的	suo you ren de
一体化	yi ti hua
我的最爱	wo de zui ai
是一项	shi yi xiang
兴奋的	xing fen de
这个城市	zhe ge cheng shi
网友观点	wang you guan dian
可真是	ke zhen shi
安全感	an quan gan
新西兰	xin xi lan
我直接	wo zhi jie
新一代	xin yi dai
吃完饭	chi wan fan
第一眼	di yi yan
都忘了	dou wang le
嫌疑人	xian yi ren
遇到过	yu dao guo
炒几个菜	chao ji ge cai
做手术	zuo shou shu
做的是	zuo de shi
打个招呼	da ge zhao hu
竟然是	jing ran shi
很多年	hen duo nian
太喜欢	tai xi huan
绝对不能	jue dui bu neng
具体情况	ju ti qing kuang
我从没	wo cong mei
这样一来	zhe yang yi lai
她的名字	ta de ming zi
甚至连	shen zhi lian
怎么说呢	zen me shuo ne
再也没有	zai ye mei you
仅此而已	jin ci er yi
很安全	hen an quan
上来了	shang lai le
出版日期	chu ban ri qi
棒极了	bang ji le
我的梦想	wo de meng xiang
有多么	you duo me
安德鲁	an de lu
全面发展	quan mian fa zhan
三年前	san nian qian
给了他	gei le ta
大幅度	da fu du
用这个	yong zhe ge
第十六条	di shi liu tiao
创造出	chuang zao chu
但不能	dan bu neng
我对你的	wo dui ni de
为啥要	wei sha yao
什么时候来	shen me shi hou lai
建立一个	jian li yi ge
优质的	you zhi de
故意的	gu yi de
就变成	jiu bian cheng
进一步加强	jin yi bu jia qiang
后悔了	hou hui le
任何的	ren he de
已经过了	yi jing guo le
责任制	ze ren zhi
会回来	hui hui lai
有这么多	you zhe me duo
这说明	zhe shuo ming
数字化	shu zi hua
纺织品	fang zhi pin
社会各界	she hui ge jie
就是她	jiu shi ta
这么个	zhe me ge
发给我	fa gei wo
告诉过你	gao su guo ni
企事业单位	qi shi ye dan wei
斯科特	si ke te
股东大会	gu dong da hui
最近都	zui jin dou
在不同	zai bu tong
就感觉	jiu gan jue
加起来	jia qi lai
从一开始	cong yi kai shi
思密达	si mi da
自由行	zi you xing
现在这样	xian zai zhe yang
交通事故	jiao tong shi gu
在一些	zai yi xie
我从来不	wo cong lai bu
感觉有点	gan jue you dian
免责声明	mian ze sheng ming
本合同	ben he tong
老师的	lao shi de
她只是	ta zhi shi
得了吧	de le ba
休息吧	xiu xi ba
我发现了	wo fa xian le
世界各地	shi jie ge di
老天爷	lao tian ye
一年前	yi nian qian
反正是	fan zheng shi
所以你要	suo yi ni yao
你当然	ni dang ran
家门口	jia men kou
抗生素	kang sheng su
软件语言	ruan jian yu yan
好辛苦	hao xin ku
农业部	nong ye bu
送货上门	song huo shang men
病人的	bing ren de
好难过	hao nan guo
气死了	qi si le
这些话	zhe xie hua
手机号	shou ji hao
表现为	biao xian wei
一辆车	yi liang che
再怎么	zai zen me
在世界	zai shi jie
肯定不	ken ding bu
早上起来	zao shang qi lai
人家说	ren jia shuo
第一部	di yi bu
去哪儿了	qu na er le
人民代表大会	ren min dai biao da hui
最后更新	zui hou geng xin
都是些	dou shi xie
才会有	cai hui you
然而我	ran er wo
我给他	wo gei ta
死去的	si qu de
市中心	shi zhong xin
一瞬间	yi shun jian
信息系统	xin xi xi tong
两个都	liang ge dou
人性化	ren xing hua
就给你	jiu gei ni
自我介绍	zi wo jie shao
突出的	tu chu de
被保险人	bei bao xian ren
保险费	bao xian fei
土耳其	tu er qi
我不怕	wo bu pa
高新技术	gao xin ji shu
我以为我	wo yi wei wo
我要找	wo yao zhao
没这么	mei zhe me
好好照顾	hao hao zhao gu
给孩子	gei hai zi
一分钱	yi fen qian
你的事	ni de shi
真幸福	zhen xing fu
那么多的	na me duo de
失去的	shi qu de
太多了吧	tai duo le ba
国家标准	guo jia biao zhun
与时俱进	yu shi ju jin
解压密码	jie ya mi ma
感觉是	gan jue shi
我去过	wo qu guo
这学期	zhe xue qi
坏消息	huai xiao xi
说些什么	shuo xie shen me
人才网	ren cai wang
新年好	xin nian hao
分支机构	fen zhi ji gou
不想要	bu xiang yao
这个世界上	zhe ge shi jie shang
回来后	hui lai hou
笑起来	xiao qi lai
新朋友	xin peng you
做准备	zuo zhun bei
在这方面	zai zhe fang mian
资本主义	zi ben zhu yi
组织实施	zu zhi shi shi
有时会	you shi hui
社会主义和谐社会	she hui zhu yi he xie she hui
保证金	bao zheng jin
十一点	shi yi dian
我的错	wo de cuo
算不算	suan bu suan
都有点	dou you dian
他身上	ta shen shang
你姐姐	ni jie jie
保护自己	bao hu zi ji
怀孕了	huai yun le
使学生	shi xue sheng
真诚的	zhen cheng de
不感兴趣	bu gan xing qu
你变了	ni bian le
吉林省	ji lin sheng
躲起来	duo qi lai
倒计时	dao ji shi
如果可以	ru guo ke yi
主要原因	zhu yao yuan yin
没感觉	mei gan jue
主要包括	zhu yao bao kuo
帮你们	bang ni men
超能力	chao neng li
退出后	tui chu hou
我的确	wo di que
不适应	bu shi ying
大眼睛	da yan jing
透明的	tou ming de
亚历克斯	ya li ke si
是是是	shi shi shi
恨不得	hen bu de
近几年	jin ji nian
吃晚餐	chi wan can
战斗力	zhan dou li
妈妈的	ma ma de
回来吗	hui lai ma
是由于	shi you yu
就自己	jiu zi ji
这个女孩	zhe ge nv hai
清楚了	qing chu le
地理位置	di li wei zhi
小东西	xiao dong xi
辞职了	ci zhi le
基本信息	ji ben xin xi
无疑是	wu yi shi
状态下	zhuang tai xia
软件简介	ruan jian jian jie
去一趟	qu yi tang
发展趋势	fa zhan qu shi
下星期	xia xing qi
就这样了	jiu zhe yang le
你一定是	ni yi ding shi
体现在	ti xian zai
听不到	ting bu dao
很无聊	hen wu liao
旅游业	lv you ye
不来了	bu lai le
从小到大	cong xiao dao da
技术创新	ji shu chuang xin
话说回来	hua shuo hui lai
显示出	xian shi chu
不是个	bu shi ge
说我们	shuo wo men
想一想	xiang yi xiang
遥远的	yao yuan de
住在一起	zhu zai yi qi
好无聊	hao wu liao
你问我	ni wen wo
也有点	ye you dian
并不会	bing bu hui
不着急	bu zhao ji
不能去	bu neng qu
很高兴认识你	hen gao xing ren shi ni
本身就是	ben shen jiu shi
祝你们	zhu ni men
众多的	zhong duo de
不回家	bu hui jia
手机短信	shou ji duan xin
第十七条	di shi qi tiao
高素质	gao su zhi
霍华德	huo hua de
静静的	jing jing de
准备工作	zhun bei gong zuo
现在没有	xian zai mei you
网络实名	wang luo shi ming
配置文件	pei zhi wen jian
我睡了	wo shui le
有史以来	you shi yi lai
带孩子	dai hai zi
让孩子	rang hai zi
这么热	zhe me re
好的呀	hao de ya
换手机	huan shou ji
反正就是	fan zheng jiu shi
被窝里	bei wo li
需要在	xu yao zai
市场化	shi chang hua
推出后	tui chu hou
即使你	ji shi ni
没有找到	mei you zhao dao
道路上	dao lu shang
相适应	xiang shi ying
爬起来	pa qi lai
告诉自己	gao su zi ji
伤心的	shang xin de
存在于	cun zai yu
有力的	you li de
可以换	ke yi huan
跟着你	gen zhe ni
研究中心	yan jiu zhong xin
第一款	di yi kuan
中国人民	zhong guo ren min
向社会	xiang she hui
小王子	xiao wang zi
这名字	zhe ming zi
我不记得	wo bu ji de
所作所为	suo zuo suo wei
这一年	zhe yi nian
全面建设小康社会	quan mian jian she xiao kang she hui
饿死了	e si le
也这么	ye zhe me
查看附件	cha kan fu jian
说明你	shuo ming ni
总是会	zong shi hui
最基本	zui ji ben
不要用	bu yao yong
专业人士	zhuan ye ren shi
发行日期	fa xing ri qi
为重点	wei zhong dian
十一月	shi yi yue
市场份额	shi chang fen e
送给我	song gei wo
有帮助	you bang zhu
就在我	jiu zai wo
一个晚上	yi ge wan shang
医疗费	yi liao fei
分不清	fen bu qing
第十八条	di shi ba tiao
这些年	zhe xie nian
丰富多彩	feng fu duo cai
带我们	dai wo men
全世界的	quan shi jie de
一直想	yi zhi xiang
就无法	jiu wu fa
一块钱	yi kuai qian
完成任务	wan cheng ren wu
被告人	bei gao ren
北京时间	bei jing shi jian
中关村	zhong guan cun
快过来	kuai guo lai
集团有限公司	ji tuan you xian gong si
一百万	yi bai wan
知识分子	zhi shi fen zi
只能用	zhi neng yong
有件事	you jian shi
代表团	dai biao tuan
看得到	kan de dao
仅代表	jin dai biao
专业课	zhuan ye ke
马克思	ma ke si
嵌入式	qian ru shi
明天要	ming tian yao
现实中	xian shi zhong
科学研究	ke xue yan jiu
政府部门	zheng fu bu men
特别多	te bie duo
交朋友	jiao peng you
什么时候开始	shen me shi hou kai shi
在全球	zai quan qiu
这些事情	zhe xie shi qing
欺负你	qi fu ni
几天了	ji tian le
中国国际	zhong guo guo ji
清晰的	qing xi de
你这样的	ni zhe yang de
建筑工程	jian zhu gong cheng
软件下载	ruan jian xia zai
这么巧	zhe me qiao
可以找到	ke yi zhao dao
你应该知道	ni ying gai zhi dao
好奇怪	hao qi guai
交易所	jiao yi suo
在哪个	zai na ge
回复了	hui fu le
我怎么能	wo zen me neng
保险箱	bao xian xiang
打给你	da gei ni
类似于	lei si yu
在英国	zai ying guo
课堂教学	ke tang jiao xue
都死了	dou si le
重大的	zhong da de
冻死了	dong si le
此操作	ci cao zuo
医学院	yi xue yuan
太迟了	tai chi le
有意义的	you yi yi de
跟我走	gen wo zou
是什么东西	shi shen me dong xi
好奇心	hao qi xin
音乐会	yin yue hui
从来都	cong lai dou
忽略了	hu lve le
不错吧	bu cuo ba
安静的	an jing de
我要做	wo yao zuo
监视器	jian shi qi
等不及	deng bu ji
我们只	wo men zhi
食品安全	shi pin an quan
一无所有	yi wu suo you
从现在起	cong xian zai qi
也有人	ye you ren
按照规定	an zhao gui ding
什么时候才能	shen me shi hou cai neng
第十九条	di shi jiu tiao
标志着	biao zhi zhe
通行证	tong xing zheng
深深地	shen shen de
报纸上	bao zhi shang
意思就是	yi si jiu shi
刚看完	gang kan wan
都不够	dou bu gou
也不一定	ye bu yi ding
产业发展	chan ye fa zhan
方向盘	fang xiang pan
反过来	fan guo lai
产品信息	chan pin xin xi
没一个	mei yi ge
举办了	ju ban le
黑龙江省	hei long jiang sheng
万圣节	wan sheng jie
你快点	ni kuai dian
怎么着	zen me zhao
怎么着	zen me zhe
活下来	huo xia lai
太瘦了	tai shou le
今天我们	jin tian wo men
具体要求	ju ti yao qiu
程序员	cheng xu yuan
亚历山大	ya li shan da
发脾气	fa pi qi
有丰富的	you feng fu de
无限的	wu xian de
当然有	dang ran you
权利的	quan li de
沙发上	sha fa shang
一个一个	yi ge yi ge
在武汉	zai wu han
我的事	wo de shi
苏格兰	su ge lan
据介绍	ju jie shao
也一直	ye yi zhi
望远镜	wang yuan jing
把孩子	ba hai zi
有文化	you wen hua
业务员	ye wu yuan
前女友	qian nv you
没觉得	mei jue de
到北京	dao bei jing
我也是啊	wo ye shi a
我不应该	wo bu ying gai
这一刻	zhe yi ke
呈现出	cheng xian chu
我从不	wo cong bu
大兄弟	da xiong di
说什么呢	shuo shen me ne
显示的	xian shi de
总不能	zong bu neng
流口水	liu kou shui
一辈子的	yi bei zi de
为了保护	wei le bao hu
一系列的	yi xi lie de
行政处分	xing zheng chu fen
生产基地	sheng chan ji di
与企业	yu qi ye
轻松的	qing song de
这个男人	zhe ge nan ren
这笔钱	zhe bi qian
北方人	bei fang ren
我不去	wo bu qu
小宝宝	xiao bao bao
但你们	dan ni men
关门了	guan men le
展示了	zhan shi le
多亏了	duo kui le
教育活动	jiao yu huo dong
开开心心	kai kai xin xin
注意点	zhu yi dian
提供一个	ti gong yi ge
手机里	shou ji li
协调发展	xie tiao fa zhan
同样是	tong yang shi
轻轻的	qing qing de
四个月	si ge yue
房地产市场	fang di chan shi chang
不幸的是	bu xing de shi
弱弱的	ruo ruo de
这周末	zhe zhou mo
同意的	tong yi de
在今天	zai jin tian
这两种	zhe liang zhong
人际关系	ren ji guan xi
特别想	te bie xiang
做任何事	zuo ren he shi
等你来	deng ni lai
会过去的	hui guo qu de
电话里	dian hua li
饮用水	yin yong shui
每次都是	mei ci dou shi
有不少	you bu shao
用完了	yong wan le
我花了	wo hua le
客服电话	ke fu dian hua
债权人	zhai quan ren
在企业	zai qi ye
没救了	mei jiu le
面临着	mian lin zhe
我要说	wo yao shuo
重口味	zhong kou wei
三分之一	san fen zhi yi
你甚至	ni shen zhi
温柔的	wen rou de
多愁善感	duo chou shan gan
越来越大	yue lai yue da
土地使用权	tu di shi yong quan
长沙市	chang sha shi
座谈会	zuo tan hui
喝酒了	he jiu le
但是他们	dan shi ta men
据我所知	ju wo suo zhi
积极参与	ji ji can yu
德先生	de xian sheng
吃饺子	chi jiao zi
小天使	xiao tian shi
心理医生	xin li yi sheng
高效的	gao xiao de
吃个饭	chi ge fan
我是认真的	wo shi ren zhen de
用户提供	yong hu ti gong
专业知识	zhuan ye zhi shi
不对劲	bu dui jin
并不知道	bing bu zhi dao
我只是个	wo zhi shi ge
几乎所有	ji hu suo you
垃圾桶	la ji tong
理论上	li lun shang
一团糟	yi tuan zao
党支部	dang zhi bu
访问量	fang wen liang
感动了	gan dong le
你发的	ni fa de
规章制度	gui zhang zhi du
醒过来	xing guo lai
很可怕	hen ke pa
这个想法	zhe ge xiang fa
有一家	you yi jia
那当然	na dang ran
努力工作	nu li gong zuo
使用方法	shi yong fang fa
乱七八糟	luan qi ba zao
一生中	yi sheng zhong
党中央	dang zhong yang
等会儿	deng hui er
总投资	zong tou zi
很长呢	hen chang ne
打不开	da bu kai
达不到	da bu dao
郑州市	zheng zhou shi
事实证明	shi shi zheng ming
好可爱啊	hao ke ai a
教育培训	jiao yu pei xun
经济社会发展	jing ji she hui fa zhan
我在这儿	wo zai zhe er
在西安	zai xi an
下一代	xia yi dai
我教你	wo jiao ni
多普达	duo pu da
基本情况	ji ben qing kuang
就不想	jiu bu xiang
生活中的	sheng huo zhong de
管理条例	guan li tiao li
冰激凌	bing ji ling
上班啊	shang ban a
迟早会	chi zao hui
认真贯彻	ren zhen guan che
在伦敦	zai lun dun
正式的	zheng shi de
中级人民法院	zhong ji ren min fa yuan
巴基斯坦	ba ji si tan
海底捞	hai di lao
想象中	xiang xiang zhong
帮他们	bang ta men
战斗机	zhan dou ji
支持下	zhi chi xia
一路上	yi lu shang
是否会	shi fou hui
让我想起	rang wo xiang qi
中学生	zhong xue sheng
住房公积金	zhu fang gong ji jin
越来越美	yue lai yue mei
微生物	wei sheng wu
不知道的	bu zhi dao de
这家店	zhe jia dian
忘不了	wang bu liao
沃尔特	wo er te
好想去	hao xiang qu
他根本	ta gen ben
那首歌	na shou ge
我这就	wo zhe jiu
有意见	you yi jian
两个星期	liang ge xing qi
到处都	dao chu dou
现代化的	xian dai hua de
更多的人	geng duo de ren
设置为	she zhi wei
事物的	shi wu de
哪怕是	na pa shi
奠定了	dian ding le
随心所欲	sui xin suo yu
招聘人数	zhao pin ren shu
脑海里	nao hai li
销售收入	xiao shou shou ru
洗个澡	xi ge zao
我这几天	wo zhe ji tian
精致的	jing zhi de
市场需求	shi chang xu qiu
厌倦了	yan juan le
闪光灯	shan guang deng
肯定能	ken ding neng
要不就	yao bu jiu
管理层	guan li ceng
这篇文章	zhe pian wen zhang
违法所得	wei fa suo de
朋友吗	peng you ma
那女人	na nv ren
一大批	yi da pi
不仅仅	bu jin jin
看看我们	kan kan wo men
为啥不	wei sha bu
可能因为	ke neng yin wei
法国人	fa guo ren
也不可能	ye bu ke neng
很好奇	hen hao qi
安全管理	an quan guan li
一切都会	yi qie dou hui
知道他	zhi dao ta
谢谢啊	xie xie a
人才培养	ren cai pei yang
多样化	duo yang hua
广播电视	guang bo dian shi
神奇的	shen qi de
中国政府	zhong guo zheng fu
而且还是	er qie hai shi
自己人	zi ji ren
对我们来说	dui wo men lai shuo
这么晚了	zhe me wan le
可怜的孩子	ke lian de hai zi
企业名录	qi ye ming lu
我们相信	wo men xiang xin
都不好	dou bu hao
妥妥的	tuo tuo de
我这种	wo zhe zhong
销售人员	xiao shou ren yuan
召开了	zhao kai le
找个人	zhao ge ren
期间的	qi jian de
在接受	zai jie shou
埃里克	ai li ke
甜甜的	tian tian de
严格执行	yan ge zhi xing
他不知道	ta bu zhi dao
下个星期	xia ge xing qi
因此而	yin ci er
深呼吸	shen hu xi
认为他	ren wei ta
本地区	ben di qu
更多信息	geng duo xin xi
我只是说	wo zhi shi shuo
原则上	yuan ze shang
美滋滋	mei zi zi
一年级	yi nian ji
很好听	hen hao ting
我试着	wo shi zhe
过年了	guo nian le
下一批	xia yi pi
保持着	bao chi zhe
也许吧	ye xu ba
找出来	zhao chu lai
跨国公司	kua guo gong si
我想她	wo xiang ta
第七章	di qi zhang
睡醒了	shui xing le
联合会	lian he hui
不习惯	bu xi guan
控制不住	kong zhi bu zhu
你只需要	ni zhi xu yao
网络营销	wang luo ying xiao
其中之一	qi zhong zhi yi
我看见了	wo kan jian le
这个家	zhe ge jia
我们寝室	wo men qin shi
除了你	chu le ni
很尴尬	hen gan ga
也已经	ye yi jing
那么美	na me mei
面对面	mian dui mian
经济增长	jing ji zeng zhang
跟不上	gen bu shang
心理健康	xin li jian kang
社会保障	she hui bao zhang
离婚了	li hun le
什么也没	shen me ye mei
一般般	yi ban ban
怎么又	zen me you
我不认识	wo bu ren shi
我得到	wo de dao
我得到	wo dei dao
是国内	shi guo nei
不能接受	bu neng jie shou
应该把	ying gai ba
离开你	li kai ni
迷路了	mi lu le
是第一次	shi di yi ci
羡慕啊	xian mu a
都可能	dou ke neng
有点多	you dian duo
那都是	na dou shi
会因为	hui yin wei
广告位	guang gao wei
约瑟夫	yue se fu
就回去	jiu hui qu
第二十条	di er shi tiao
要做什么	yao zuo shen me
保健品	bao jian pin
还好我	hai hao wo
中国经济	zhong guo jing ji
根本不是	gen ben bu shi
该怎么做	gai zen me zuo
对外开放	dui wai kai fang
相关专业	xiang guan zhuan ye
移动电话	yi dong dian hua
他的妻子	ta de qi zi
网站建设	wang zhan jian she
在考虑	zai kao lv
增强了	zeng qiang le
就是就是	jiu shi jiu shi
重要作用	zhong yao zuo yong
安慰自己	an wei zi ji
男主角	nan zhu jue
表现在	biao xian zai
很不好	hen bu hao
长头发	chang tou fa
麦克风	mai ke feng
队伍建设	dui wu jian she
不是人	bu shi ren
不论是	bu lun shi
这三个	zhe san ge
野生动物	ye sheng dong wu
国际贸易	guo ji mao yi
最优秀的	zui you xiu de
由中国	you zhong guo
到那里	dao na li
注册资金	zhu ce zi jin
但是没有	dan shi mei you
发行公司	fa xing gong si
时间到了	shi jian dao le
恶作剧	e zuo ju
找借口	zhao jie kou
有关法律法规	you guan fa lv fa gui
既然是	ji ran shi
漂亮了	piao liang le
还木有	hai mu you
打篮球	da lan qiu
孤独的	gu du de
为主题	wei zhu ti
比较容易	bi jiao rong yi
副总裁	fu zong cai
信息产业部	xin xi chan ye bu
发展中	fa zhan zhong
都来了	dou lai le
一些问题	yi xie wen ti
我有事	wo you shi
因为这样	yin wei zhe yang
提供者	ti gong zhe
遇见你	yu jian ni
可以得到	ke yi de dao
在梦里	zai meng li
我他妈	wo ta ma
刚回来	gang hui lai
是一名	shi yi ming
主要产品	zhu yao chan pin
生产能力	sheng chan neng li
的一些	de yi xie
他来了	ta lai le
即便是	ji bian shi
波士顿	bo shi dun
你看了	ni kan le
我说的话	wo shuo de hua
棒棒的	bang bang de
不多了	bu duo le
需要时间	xu yao shi jian
生产厂家	sheng chan chang jia
不承认	bu cheng ren
那么长	na me chang
实用的	shi yong de
已经结束了	yi jing jie shu le
为广大	wei guang da
国民党	guo min dang
一下了	yi xia le
一起住	yi qi zhu
骑自行车	qi zi xing che
自然会	zi ran hui
我尽量	wo jin liang
中文版	zhong wen ban
地板上	di ban shang
鸡尾酒	ji wei jiu
也都是	ye dou shi
不关心	bu guan xin
火车票	huo che piao
不管怎么样	bu guan zen me yang
随时随地	sui shi sui di
不会让你	bu hui rang ni
太长了	tai chang le
通知书	tong zhi shu
说什么了	shuo shen me le
在办公室	zai ban gong shi
居然有	ju ran you
试一试	shi yi shi
专注于	zhuan zhu yu
等待着	deng dai zhe
是怎么了	shi zen me le
电视节目	dian shi jie mu
运气好	yun qi hao
爸爸妈妈	ba ba ma ma
我的生命	wo de sheng ming
你的爱	ni de ai
偷走了	tou zou le
打火机	da huo ji
服务于	fu wu yu
实习生	shi xi sheng
能告诉我	neng gao su wo
针对性	zhen dui xing
非常好的	fei chang hao de
培训中心	pei xun zhong xin
说好了	shuo hao le
来形容	lai xing rong
非常抱歉	fei chang bao qian
为代表	wei dai biao
想不想	xiang bu xiang
重要组成	zhong yao zu cheng
不快乐	bu kuai le
发布会	fa bu hui
你也一样	ni ye yi yang
我去年	wo qu nian
虽然有	sui ran you
创造性	chuang zao xing
我想到	wo xiang dao
这封信	zhe feng xin
在你面前	zai ni mian qian
下定决心	xia ding jue xin
又回来了	you hui lai le
抓紧时间	zhua jin shi jian
请各位	qing ge wei
很早就	hen zao jiu
要通过	yao tong guo
与国际	yu guo ji
信息发布	xin xi fa bu
没看懂	mei kan dong
现代化建设	xian dai hua jian she
领导班子	ling dao ban zi
找不到了	zhao bu dao le
长期以来	chang qi yi lai
在欧洲	zai ou zhou
体制改革	ti zhi gai ge
有价值的	you jia zhi de
带他们	dai ta men
留学生	liu xue sheng
我没看到	wo mei kan dao
要进行	yao jin xing
职业资格	zhi ye zi ge
银行卡	yin hang ka
中医药	zhong yi yao
旧金山	jiu jin shan
没有说	mei you shuo
你真好	ni zhen hao
阿富汗	a fu han
在今年	zai jin nian
众所周知	zhong suo zhou zhi
消失的	xiao shi de
我平时	wo ping shi
找你了	zhao ni le
说出了	shuo chu le
你们应该	ni men ying gai
更适合	geng shi he
日常生活	ri chang sheng huo
在想什么	zai xiang shen me
前所未有	qian suo wei you
赶不上	gan bu shang
去死吧	qu si ba
个人资料	ge ren zi liao
来实现	lai shi xian
舒适的	shu shi de
副教授	fu jiao shou
做任何	zuo ren he
不能把	bu neng ba
副部长	fu bu zhang
可以接受	ke yi jie shou
要学会	yao xue hui
应注意	ying zhu yi
道路交通	dao lu jiao tong
就在于	jiu zai yu
指挥部	zhi hui bu
革命的	ge ming de
小屁孩	xiao pi hai
文件中	wen jian zhong
驱动程序	qu dong cheng xu
神经病	shen jing bing
天天开心	tian tian kai xin
法律规定	fa lv gui ding
创始人	chuang shi ren
而且有	er qie you
目击者	mu ji zhe
被一个	bei yi ge
说再见	shuo zai jian
极大的	ji da de
在巴黎	zai ba li
经济社会	jing ji she hui
可通过	ke tong guo
小弟弟	xiao di di
举行了	ju xing le
最可爱	zui ke ai
这个机会	zhe ge ji hui
意义上	yi yi shang
多年前	duo nian qian
进去吧	jin qu ba
好像你	hao xiang ni
著作权	zhu zuo quan
不给你	bu gei ni
昨天下午	zuo tian xia wu
一年多	yi nian duo
主要还是	zhu yao hai shi
代言人	dai yan ren
万元以下	wan yuan yi xia
我跟她	wo gen ta
最主要的	zui zhu yao de
都认为	dou ren wei
接受不了	jie shou bu liao
你又要	ni you yao
我本来就	wo ben lai jiu
拉黑了	la hei le
起来的	qi lai de
不是这个	bu shi zhe ge
没有呀	mei you ya
不错了	bu cuo le
我同事	wo tong shi
改变主意	gai bian zhu yi
很伤心	hen shang xin
太疯狂了	tai feng kuang le
这种方法	zhe zhong fang fa
飞机上	fei ji shang
唱片公司	chang pian gong si
经过了	jing guo le
乖乖的	guai guai de
侵犯了	qin fan le
由国家	you guo jia
很快的	hen kuai de
这有什么	zhe you shen me
不舍得	bu she de
寂寞的	ji mo de
很方便	hen fang bian
最容易	zui rong yi
夏威夷	xia wei yi
看错了	kan cuo le
自己家	zi ji jia
分开了	fen kai le
陌生的	mo sheng de
他们对	ta men dui
记不住	ji bu zhu
一生的	yi sheng de
基础知识	ji chu zhi shi
有钱了	you qian le
不想干了	bu xiang gan le
事情了	shi qing le
污染物	wu ran wu
维克多	wei ke duo
技术服务	ji shu fu wu
那本书	na ben shu
保护好	bao hu hao
来看我	lai kan wo
包含了	bao han le
其实就是	qi shi jiu shi
共同所有	gong tong suo you
不要怕	bu yao pa
你的电话	ni de dian hua
没有理由	mei you li you
怎么处理	zen me chu li
成一个	cheng yi ge
珍贵的	zhen gui de
本专业	ben zhuan ye
还不到	hai bu dao
表达了	biao da le
生命力	sheng ming li
碰到了	peng dao le
代表着	dai biao zhe
向他们	xiang ta men
自己吧	zi ji ba
就醒了	jiu xing le
了什么	le shen me
电动车	dian dong che
职业生涯	zhi ye sheng ya
供应链	gong ying lian
伤心了	shang xin le
建设用地	jian she yong di
起到了	qi dao le
提供给	ti gong gei
三分钟	san fen zhong
度过了	du guo le
滚出去	gun chu qu
那辆车	na liang che
集装箱	ji zhuang xiang
你明白吗	ni ming bai ma
行政管理部门	xing zheng guan li bu men
用户可以	yong hu ke yi
一下下	yi xia xia
有一个人	you yi ge ren
感动的	gan dong de
这种时候	zhe zhong shi hou
我们再	wo men zai
不同于	bu tong yu
当地人	dang di ren
第二十一条	di er shi yi tiao
真好啊	zhen hao a
采取的	cai qu de
好好学习	hao hao xue xi
说你们	shuo ni men
建设单位	jian she dan wei
偷偷的	tou tou de
过分了	guo fen le
会给你	hui gei ni
你们自己	ni men zi ji
说过了	shuo guo le
老头子	lao tou zi
教职工	jiao zhi gong
厉害啊	li hai a
真厉害	zhen li hai
上班呢	shang ban ne
共同努力	gong tong nu li
纪念品	ji nian pin
说错了	shuo cuo le
等功能	deng gong neng
仔细看	zi xi kan
你想想	ni xiang xiang
我来帮你	wo lai bang ni
科技成果	ke ji cheng guo
那怎么	na zen me
我最爱	wo zui ai
快走吧	kuai zou ba
你能帮我	ni neng bang wo
以后不	yi hou bu
热水器	re shui qi
轻轻地	qing qing de
进一步的	jin yi bu de
不吃饭	bu chi fan
无语了	wu yu le
工作啊	gong zuo a
放心了	fang xin le
毕业论文	bi ye lun wen
很紧张	hen jin zhang
说明了	shuo ming le
人民检察院	ren min jian cha yuan
不利于	bu li yu
我简直	wo jian zhi
我们国家	wo men guo jia
有点奇怪	you dian qi guai
人民共和国	ren min gong he guo
控制在	kong zhi zai
能力强	neng li qiang
不像你	bu xiang ni
对所有	dui suo you
和相关	he xiang guan
沈阳市	shen yang shi
能接受	neng jie shou
实话实说	shi hua shi shuo
我可不是	wo ke bu shi
在前面	zai qian mian
财政部门	cai zheng bu men
零售价	ling shou jia
很荣幸	hen rong xing
才没有	cai mei you
不告诉你	bu gao su ni
记错了	ji cuo le
别无选择	bie wu xuan ze
找对象	zhao dui xiang
菲律宾	fei lv bin
可口可乐	ke kou ke le
情何以堪	qing he yi kan
他们现在	ta men xian zai
不是那么	bu shi na me
很快乐	hen kuai le
起来吧	qi lai ba
留给我	liu gei wo
你如果	ni ru guo
会说话	hui shuo hua
该项目	gai xiang mu
我唯一	wo wei yi
你跟她	ni gen ta
一个好的	yi ge hao de
支付宝	zhi fu bao
选择题	xuan ze ti
小动物	xiao dong wu
他甚至	ta shen zhi
就是让	jiu shi rang
同一天	tong yi tian
自主创新	zi zhu chuang xin
期待着	qi dai zhe
行李箱	xing li xiang
看看我的	kan kan wo de
发展战略	fa zhan zhan lve
发烧了	fa shao le
甚至不	shen zhi bu
见过他	jian guo ta
大使馆	da shi guan
据统计	ju tong ji
赚钱的	zhuan qian de
会不会是	hui bu hui shi
不低于	bu di yu
本报记者	ben bao ji zhe
监护人	jian hu ren
回老家	hui lao jia
经营活动	jing ying huo dong
三个字	san ge zi
咖啡厅	ka fei ting
大规模的	da gui mo de
有足够	you zu gou
从而使	cong er shi
交通工具	jiao tong gong ju
最好还是	zui hao hai shi
不忍心	bu ren xin
意外的	yi wai de
我受够了	wo shou gou le
终点站	zhong dian zhan
就给我	jiu gei wo
第二十二条	di er shi er tiao
好基友	hao ji you
提供服务	ti gong fu wu
等一等	deng yi deng
各级政府	ge ji zheng fu
出了问题	chu le wen ti
下一站	xia yi zhan
小盆友	xiao pen you
蝙蝠侠	bian fu xia
在我心里	zai wo xin li
本地人	ben di ren
听证会	ting zheng hui
他的脸	ta de lian
你看着	ni kan zhe
为目标	wei mu biao
去找她	qu zhao ta
这个话题	zhe ge hua ti
粉红色	fen hong se
如果你觉得	ru guo ni jue de
我更喜欢	wo geng xi huan
提出申请	ti chu shen qing
而这些	er zhe xie
我又不	wo you bu
这么简单	zhe me jian dan
多余的	duo yu de
文件名	wen jian ming
有点冷	you dian leng
伊丽莎白	yi li sha bai
老实人	lao shi ren
感觉如何	gan jue ru he
一看到	yi kan dao
共享软件	gong xiang ruan jian
洗发水	xi fa shui
什么话	shen me hua
副市长	fu shi zhang
矿泉水	kuang quan shui
不远了	bu yuan le
发帖数	fa tie shu
货到付款	huo dao fu kuan
本站所有	ben zhan suo you
一直有	yi zhi you
什么牌子	shen me pai zi
突然想到	tu ran xiang dao
在国家	zai guo jia
比亚迪	bi ya di
再继续	zai ji xu
感觉到了	gan jue dao le
外商投资企业	wai shang tou zi qi ye
有工作	you gong zuo
李先生	li xian sheng
在你身边	zai ni shen bian
让人们	rang ren men
娱乐圈	yu le quan
他需要	ta xu yao
共青团	gong qing tuan
深入开展	shen ru kai zhan
他希望	ta xi wang
采取措施	cai qu cuo shi
不少人	bu shao ren
过不了	guo bu liao
无法自拔	wu fa zi ba
纪录片	ji lu pian
为国家	wei guo jia
锻炼身体	duan lian shen ti
所得税	suo de shui
副会长	fu hui zhang
怎么用	zen me yong
在机场	zai ji chang
有什么区别	you shen me qu bie
不会因为	bu hui yin wei
本科生	ben ke sheng
建议您	jian yi nin
很复杂	hen fu za
特殊情况	te shu qing kuang
糟透了	zao tou le
有没有什么	you mei you shen me
每小时	mei xiao shi
什么时候回来	shen me shi hou hui lai
新回复	xin hui fu
很久没有	hen jiu mei you
考虑过	kao lv guo
又是一个	you shi yi ge
为了不	wei le bu
加入了	jia ru le
在身边	zai shen bian
多少个	duo shao ge
太危险了	tai wei xian le
是这样吗	shi zhe yang ma
分析师	fen xi shi
沉浸在	chen jin zai
我还不知道	wo hai bu zhi dao
又怎样	you zen yang
想太多	xiang tai duo
坚实的	jian shi de
专业技术人员	zhuan ye ji shu ren yuan
那玩意	na wan yi
我也来	wo ye lai
他不想	ta bu xiang
臭豆腐	chou dou fu
认可的	ren ke de
就再也	jiu zai ye
攻击的	gong ji de
她总是	ta zong shi
占地面积	zhan di mian ji
有勇气	you yong qi
冰箱里	bing xiang li
你干什么	ni gan shen me
打广告	da guang gao
感同身受	gan tong shen shou
媳妇儿	xi fu er
公布了	gong bu le
自以为	zi yi wei
没有吧	mei you ba
你回去	ni hui qu
生产商	sheng chan shang
你也来	ni ye lai
失恋了	shi lian le
明天开始	ming tian kai shi
没有错	mei you cuo
这么远	zhe me yuan
没有机会	mei you ji hui
在我身边	zai wo shen bian
我的房间	wo de fang jian
拿回来	na hui lai
可直接	ke zhi jie
科技创新	ke ji chuang xin
更新日期	geng xin ri qi
感到很	gan dao hen
正在进行	zheng zai jin xing
以前在	yi qian zai
高级会员	gao ji hui yuan
制作人	zhi zuo ren
数据线	shu ju xian
还在吗	hai zai ma
叫上我	jiao shang wo
他告诉我	ta gao su wo
理事长	li shi zhang
有关单位	you guan dan wei
忘了我	wang le wo
也差不多	ye cha bu duo
都是很	dou shi hen
可以帮助	ke yi bang zhu
西门子	xi men zi
请通知	qing tong zhi
要做到	yao zuo dao
去看医生	qu kan yi sheng
学生会	xue sheng hui
半导体	ban dao ti
非常非常	fei chang fei chang
尽可能	jin ke neng
人来说	ren lai shuo
和家人	he jia ren
为主体	wei zhu ti
期限内	qi xian nei
重要内容	zhong yao nei rong
地方人民政府	di fang ren min zheng fu
我的家	wo de jia
我得了	wo de le
我要求	wo yao qiu
战争中	zhan zheng zhong
这么高	zhe me gao
回北京	hui bei jing
那你说	na ni shuo
杰克逊	jie ke xun
服务质量	fu wu zhi liang
职业技术学院	zhi ye ji shu xue yuan
你这么一说	ni zhe me yi shuo
停不下来	ting bu xia lai
对那些	dui na xie
他还在	ta hai zai
没有见过	mei you jian guo
没有这个	mei you zhe ge
市场竞争	shi chang jing zheng
意识的	yi shi de
免费下载	mian fei xia zai
很多地方	hen duo di fang
相关资料	xiang guan zi liao
不健康	bu jian kang
然后你就	ran hou ni jiu
发际线	fa ji xian
很多钱	hen duo qian
绝不能	jue bu neng
速度快	su du kuai
大多是	da duo shi
要回来	yao hui lai
下载速度	xia zai su du
随便你	sui bian ni
进监狱	jin jian yu
微波炉	wei bo lu
小心翼翼	xiao xin yi yi
第二季	di er ji
好多啊	hao duo a
内容是	nei rong shi
晚上去	wan shang qu
我不太	wo bu tai
要充分	yao chong fen
他是我	ta shi wo
下午茶	xia wu cha
发生什么	fa sheng shen me
进一步提高	jin yi bu ti gao
我并不是	wo bing bu shi
思想政治	si xiang zheng zhi
带回去	dai hui qu
最后一句	zui hou yi ju
研究人员	yan jiu ren yuan
这个意思	zhe ge yi si
我又要	wo you yao
手机号码	shou ji hao ma
思想道德	si xiang dao de
放出来	fang chu lai
就那样	jiu na yang
严格按照	yan ge an zhao
副总经理	fu zong jing li
被认为	bei ren wei
这不是我	zhe bu shi wo
我那时	wo na shi
要哭了	yao ku le
西安市	xi an shi
找我们	zhao wo men
好感动	hao gan dong
我只好	wo zhi hao
批发市场	pi fa shi chang
全自动	quan zi dong
新生活	xin sheng huo
两个孩子	liang ge hai zi
换句话说	huan ju hua shuo
继承人	ji cheng ren
邓小平	deng xiao ping
我死了	wo si le
活着的	huo zhe de
骗人的	pian ren de
第一次看到	di yi ci kan dao
不管了	bu guan le
经营权	jing ying quan
往前走	wang qian zou
你什么	ni shen me
录像带	lu xiang dai
一直以为	yi zhi yi wei
讲故事	jiang gu shi
欢迎加入	huan ying jia ru
偷东西	tou dong xi
夜总会	ye zong hui
有不同	you bu tong
最好看	zui hao kan
害怕了	hai pa le
质量问题	zhi liang wen ti
推荐给	tui jian gei
我们党	wo men dang
没有别的	mei you bie de
总是有	zong shi you
走了吗	zou le ma
这个消息	zhe ge xiao xi
高性能	gao xing neng
站出来	zhan chu lai
自己找	zi ji zhao
体育场	ti yu chang
关注点	guan zhu dian
艰难的	jian nan de
好一些	hao yi xie
很兴奋	hen xing fen
不可避免	bu ke bi mian
哎哟喂	ai yo wei
哎哟喂	ai you wei
以防万一	yi fang wan yi
想起来了	xiang qi lai le
风景区	feng jing qu
从根本上	cong gen ben shang
安全带	an quan dai
一塌糊涂	yi ta hu tu
不是不是	bu shi bu shi
对于我	dui yu wo
不要动	bu yao dong
我再也不	wo zai ye bu
突然想起	tu ran xiang qi
你你你	ni ni ni
今天刚	jin tian gang
第三天	di san tian
宁波市	ning bo shi
停止了	ting zhi le
还包括	hai bao kuo
在社会	zai she hui
不如你	bu ru ni
右边的	you bian de
现在还是	xian zai hai shi
社会团体	she hui tuan ti
我知道啊	wo zhi dao a
所有信息	suo you xin xi
张家界	zhang jia jie
的地址	de di zhi
构成了	gou cheng le
个人信息	ge ren xin xi
收视率	shou shi lv
社会化	she hui hua
我这样	wo zhe yang
这么久了	zhe me jiu le
理发师	li fa shi
在什么	zai shen me
没有发现	mei you fa xian
被偷了	bei tou le
有一点点	you yi dian dian
基督教	ji du jiao
没人要	mei ren yao
无人机	wu ren ji
人太多	ren tai duo
在韩国	zai han guo
移动的	yi dong de
不了了	bu liao le
管理中心	guan li zhong xin
因为他是	yin wei ta shi
好了好了	hao le hao le
让我们一起	rang wo men yi qi
通讯地址	tong xun di zhi
这么干	zhe me gan
那真是	na zhen shi
拍出来	pai chu lai
买什么	mai shen me
到的时候	dao de shi hou
找个地方	zhao ge di fang
产品规格	chan pin gui ge
胆小鬼	dan xiao gui
这是她	zhe shi ta
不爱吃	bu ai chi
副所长	fu suo zhang
提高到	ti gao dao
没用过	mei yong guo
那两个	na liang ge
要根据	yao gen ju
上世纪	shang shi ji
年月日	nian yue ri
因此在	yin ci zai
中国市场	zhong guo shi chang
狗娘养的	gou niang yang de
计算机的	ji suan ji de
不要被	bu yao bei
就是觉得	jiu shi jue de
使自己	shi zi ji
阿弥陀佛	e mi tuo fo
十几年	shi ji nian
问题吧	wen ti ba
不理我	bu li wo
验证码	yan zheng ma
左边的	zuo bian de
我的电话	wo de dian hua
平安夜	ping an ye
我等着	wo deng zhe
到处跑	dao chu pao
主要用于	zhu yao yong yu
一致的	yi zhi de
伏特加	fu te jia
大部分的	da bu fen de
第二十三条	di er shi san tiao
我不想要	wo bu xiang yao
优良的	you liang de
比起来	bi qi lai
压力大	ya li da
都有自己	dou you zi ji
智能化	zhi neng hua
用心的	yong xin de
恕我直言	shu wo zhi yan
看得见	kan de jian
首席执行官	shou xi zhi xing guan
基础设施建设	ji chu she shi jian she
吵架了	chao jia le
控制系统	kong zhi xi tong
吃不了	chi bu liao
暂时不	zan shi bu
你为了	ni wei le
吃不下	chi bu xia
副院长	fu yuan zhang
这个周末	zhe ge zhou mo
安装了	an zhuang le
今天上午	jin tian shang wu
一路平安	yi lu ping an
违反了	wei fan le
这个字	zhe ge zi
去上课	qu shang ke
我想买	wo xiang mai
越野车	yue ye che
别跟我	bie gen wo
未婚妻	wei hun qi
吃宵夜	chi xiao ye
带给你	dai gei ni
原来我	yuan lai wo
就只是	jiu zhi shi
一起工作	yi qi gong zuo
吓我一跳	xia wo yi tiao
乌鲁木齐	wu lu mu qi
企业发展	qi ye fa zhan
实施细则	shi shi xi ze
大概有	da gai you
起这么早	qi zhe me zao
什么颜色	shen me yan se
还是一个	hai shi yi ge
院子里	yuan zi li
驾驶证	jia shi zheng
穿什么	chuan shen me
背景音乐	bei jing yin yue
没听到	mei ting dao
负能量	fu neng liang
彻底的	che di de
有用吗	you yong ma
放进去	fang jin qu
自来水	zi lai shui
你还好吧	ni hai hao ba
理所当然	li suo dang ran
我奶奶	wo nai nai
不要啊	bu yao a
为了达到	wei le da dao
写作业	xie zuo ye
我不行	wo bu xing
心想事成	xin xiang shi cheng
有感觉	you gan jue
女孩们	nv hai men
谢谢合作	xie xie he zuo
好怀念	hao huai nian
不过来	bu guo lai
大人物	da ren wu
发表者	fa biao zhe
可以给我	ke yi gei wo
我听到了	wo ting dao le
电子政务	dian zi zheng wu
研究成果	yan jiu cheng guo
并且在	bing qie zai
我依然	wo yi ran
残酷的	can ku de
满脑子	man nao zi
那个啥	na ge sha
陷入了	xian ru le
他今天	ta jin tian
好好想想	hao hao xiang xiang
被我们	bei wo men
回宿舍	hui su she
我该怎么	wo gai zen me
注意身体啊	zhu yi shen ti a
加快发展	jia kuai fa zhan
独自一人	du zi yi ren
整件事	zheng jian shi
又如何	you ru he
这天气	zhe tian qi
一个机会	yi ge ji hui
我说什么	wo shuo shen me
不太一样	bu tai yi yang
什么也没有	shen me ye mei you
只希望	zhi xi wang
地方吗	di fang ma
全力以赴	quan li yi fu
正处于	zheng chu yu
在附近	zai fu jin
是什么样	shi shen me yang
就等于	jiu deng yu
产业链	chan ye lian
你懂吗	ni dong ma
拿过来	na guo lai
走下去	zou xia qu
超级好	chao ji hao
变压器	bian ya qi
离家出走	li jia chu zou
第一年	di yi nian
冷死了	leng si le
没有想到	mei you xiang dao
相反的	xiang fan de
在他们的	zai ta men de
二年级	er nian ji
所在地区	suo zai di qu
经理人	jing li ren
一只手	yi zhi shou
崭新的	zhan xin de
安德烈	an de lie
悲伤的	bei shang de
杀毒软件	sha du ruan jian
你走吧	ni zou ba
睡懒觉	shui lan jiao
西班牙语	xi ban ya yu
但至少	dan zhi shao
眼睛里	yan jing li
县政府	xian zheng fu
用不了	yong bu liao
快死了	kuai si le
美味的	mei wei de
发展中国家	fa zhan zhong guo jia
走过去	zou guo qu
全心全意	quan xin quan yi
绝大部分	jue da bu fen
在空中	zai kong zhong
医疗卫生	yi liao wei sheng
九寨沟	jiu zhai gou
一秒钟	yi miao zhong
有我们	you wo men
你走了	ni zou le
更需要	geng xu yao
这是给	zhe shi gei
此时此刻	ci shi ci ke
老老实实	lao lao shi shi
人力资源管理	ren li zi yuan guan li
要等到	yao deng dao
党风廉政建设	dang feng lian zheng jian she
生物钟	sheng wu zhong
等情况	deng qing kuang
几天前	ji tian qian
不是不	bu shi bu
还没呢	hai mei ne
我住在	wo zhu zai
放下了	fang xia le
破解版	po jie ban
只看到	zhi kan dao
经常会	jing chang hui
这么难	zhe me nan
信息来源	xin xi lai yuan
一天天	yi tian tian
中央电视台	zhong yang dian shi tai
去吃饭	qu chi fan
比去年	bi qu nian
一丢丢	yi diu diu
一起生活	yi qi sheng huo
为了保证	wei le bao zheng
喝啤酒	he pi jiu
真是好	zhen shi hao
大公司	da gong si
也还是	ye hai shi
第四节	di si jie
幸存者	xing cun zhe
可分为	ke fen wei
社会科学	she hui ke xue
走过来	zou guo lai
在当地	zai dang di
不具备	bu ju bei
有一条	you yi tiao
去不去	qu bu qu
很便宜	hen pian yi
那么可爱	na me ke ai
你不是要	ni bu shi yao
是什么人	shi shen me ren
葡萄牙	pu tao ya
基督徒	ji du tu
自言自语	zi yan zi yu
哥伦比亚	ge lun bi ya
十字架	shi zi jia
详细内容	xiang xi nei rong
编辑器	bian ji qi
一件事情	yi jian shi qing
致命的	zhi ming de
元人民币	yuan ren min bi
看得出	kan de chu
干嘛啊	gan ma a
差不多吧	cha bu duo ba
进行调查	jin xing diao cha
一个国家	yi ge guo jia
竞争中	jing zheng zhong
认真学习	ren zhen xue xi
青春期	qing chun qi
在门口	zai men kou
不怎么样	bu zen me yang
我想在	wo xiang zai
自己看	zi ji kan
而产生	er chan sheng
好难受	hao nan shou
是不是在	shi bu shi zai
跑出来	pao chu lai
不信任	bu xin ren
不明显	bu ming xian
远远的	yuan yuan de
相信我们	xiang xin wo men
一巴掌	yi ba zhang
把一个	ba yi ge
请问你是	qing wen ni shi
实体店	shi ti dian
来完成	lai wan cheng
太丑了	tai chou le
失败者	shi bai zhe
感觉不到	gan jue bu dao
自然是	zi ran shi
请及时	qing ji shi
经济建设	jing ji jian she
上海证券交易所	shang hai zheng quan jiao yi suo
熊孩子	xiong hai zi
不知道该怎么	bu zhi dao gai zen me
因为现在	yin wei xian zai
有线电视	you xian dian shi
看见他	kan jian ta
工作环境	gong zuo huan jing
什么什么	shen me shen me
给你带	gei ni dai
照片里	zhao pian li
玛格丽特	ma ge li te
解决办法	jie jue ban fa
有危险	you wei xian
被逮捕	bei dai bu
以任何	yi ren he
表面上	biao mian shang
比利时	bi li shi
咖啡馆	ka fei guan
没地方	mei di fang
在调查	zai diao cha
怎么弄	zen me nong
要上班	yao shang ban
该不会	gai bu hui
威尼斯	wei ni si
指甲油	zhi jia you
动起来	dong qi lai
屏幕上	ping mu shang
第二届	di er jie
要进一步	yao jin yi bu
天天在	tian tian zai
高新区	gao xin qu
现在这	xian zai zhe
那么小	na me xiao
往往会	wang wang hui
星期日	xing qi ri
龙头企业	long tou qi ye
上升到	shang sheng dao
一样吗	yi yang ma
跟自己	gen zi ji
快睡吧	kuai shui ba
不动产	bu dong chan
土地上	tu di shang
我还真	wo hai zhen
金字塔	jin zi ta
好像我	hao xiang wo
我才知道	wo cai zhi dao
是什么啊	shi shen me a
有问题的	you wen ti de
马上去	ma shang qu
在楼下	zai lou xia
犯罪嫌疑人	fan zui xian yi ren
都不懂	dou bu dong
要一直	yao yi zhi
有机会的	you ji hui de
谈不上	tan bu shang
在法国	zai fa guo
可以穿	ke yi chuan
招聘信息	zhao pin xin xi
太差了	tai cha le
总面积	zong mian ji
背景下	bei jing xia
拖拉机	tuo la ji
在所有	zai suo you
必不可少	bi bu ke shao
大面积	da mian ji
天气好	tian qi hao
最简单的	zui jian dan de
胡思乱想	hu si luan xiang
记录的	ji lu de
算不上	suan bu shang
我把他	wo ba ta
穆斯林	mu si lin
失望了	shi wang le
发电机	fa dian ji
我受不了	wo shou bu liao
找回来	zhao hui lai
企业中	qi ye zhong
第二十四条	di er shi si tiao
大学毕业	da xue bi ye
社会上	she hui shang
说到底	shuo dao di
为确保	wei que bao
但后来	dan hou lai
吃一顿	chi yi dun
属于自己	shu yu zi ji
电子书	dian zi shu
就有点	jiu you dian
据说是	ju shuo shi
共产主义	gong chan zhu yi
又觉得	you jue de
新课程	xin ke cheng
极好的	ji hao de
客气了	ke qi le
下一篇	xia yi pian
沉重的	chen zhong de
内容简介	nei rong jian jie
凝聚力	ning ju li
一起啊	yi qi a
行了吧	xing le ba
心里的	xin li de
在车里	zai che li
在酒吧	zai jiu ba
别客气	bie ke qi
聊聊天	liao liao tian
我这两天	wo zhe liang tian
我才发现	wo cai fa xian
萨达姆	sa da mu
非常棒	fei chang bang
看到一个	kan dao yi ge
纯洁的	chun jie de
吃饭吧	chi fan ba
我们终于	wo men zhong yu
爱因斯坦	ai yin si tan
手续费	shou xu fei
也许能	ye xu neng
准考证	zhun kao zheng
坐地铁	zuo di tie
至少是	zhi shao shi
登记表	deng ji biao
知名的	zhi ming de
奥地利	ao di li
这么近	zhe me jin
常委会	chang wei hui
接触的	jie chu de
大老远	da lao yuan
气死我了	qi si wo le
解决方法	jie jue fang fa
我们决定	wo men jue ding
洗面奶	xi mian nai
成为一名	cheng wei yi ming
好天气	hao tian qi
失望的	shi wang de
不错呀	bu cuo ya
国家机关	guo jia ji guan
工作上	gong zuo shang
会引起	hui yin qi
别着急	bie zhao ji
请问您	qing wen nin
长得快	zhang de kuai
付出了	fu chu le
特价机票	te jia ji piao
我的心情	wo de xin qing
在一定程度上	zai yi ding cheng du shang
想问一下	xiang wen yi xia
王先生	wang xian sheng
直接责任人员	zhi jie ze ren ren yuan
根本就是	gen ben jiu shi
经验丰富	jing yan feng fu
保持在	bao chi zai
吃不完	chi bu wan
在网站	zai wang zhan
是不是有	shi bu shi you
出去玩了	chu qu wan le
多休息	duo xiu xi
工作的人	gong zuo de ren
综合素质	zong he su zhi
软件开发	ruan jian kai fa
官方网站	guan fang wang zhan
各地区	ge di qu
没听说过	mei ting shuo guo
我想把	wo xiang ba
服务商	fu wu shang
虽然在	sui ran zai
项目经理	xiang mu jing li
最开始	zui kai shi
写下来	xie xia lai
出去走走	chu qu zou zou
对他来说	dui ta lai shuo
小提琴	xiao ti qin
有看到	you kan dao
如果把	ru guo ba
执业资格	zhi ye zi ge
一两个	yi liang ge
别这么说	bie zhe me shuo
任何时候	ren he shi hou
我才不要	wo cai bu yao
虽然不是	sui ran bu shi
更重要的	geng zhong yao de
不听话	bu ting hua
误会了	wu hui le
一点不	yi dian bu
专业人员	zhuan ye ren yuan
中没有	zhong mei you
但是当	dan shi dang
物质的	wu zhi de
禽流感	qin liu gan
紧急情况	jin ji qing kuang
口香糖	kou xiang tang
你可真	ni ke zhen
你爱我	ni ai wo
共同点	gong tong dian
爆米花	bao mi hua
太无聊了	tai wu liao le
太幸福了	tai xing fu le
相抵触	xiang di chu
我心中	wo xin zhong
出问题	chu wen ti
改名字	gai ming zi
局域网	ju yu wang
我到了	wo dao le
给我个	gei wo ge
那个东西	na ge dong xi
旅游局	lv you ju
真让人	zhen rang ren
帮帮忙	bang bang mang
我打了	wo da le
站在这里	zhan zai zhe li
创造力	chuang zao li
贵公司	gui gong si
工程项目	gong cheng xiang mu
逃跑了	tao pao le
鼓浪屿	gu lang yu
没文化	mei wen hua
规定了	gui ding le
产品价格	chan pin jia ge
抢不到	qiang bu dao
救不了	jiu bu liao
一年四季	yi nian si ji
我也就	wo ye jiu
看看她	kan kan ta
三年级	san nian ji
几个月了	ji ge yue le
一年后	yi nian hou
硕士学位	shuo shi xue wei
足够了	zu gou le
在其他	zai qi ta
不足以	bu zu yi
人太多了	ren tai duo le
什么感觉	shen me gan jue
想念你	xiang nian ni
拉斯维加斯	la si wei jia si
解释了	jie shi le
博士学位	bo shi xue wei
普洱茶	pu er cha
火车上	huo che shang
长得帅	zhang de shuai
正常使用	zheng chang shi yong
用电脑	yong dian nao
捡起来	jian qi lai
长大后	zhang da hou
你那是	ni na shi
给我吗	gei wo ma
找你们	zhao ni men
继续下去	ji xu xia qu
是什么样子	shi shen me yang zi
地铁站	di tie zhan
你要不	ni yao bu
挡住了	dang zhu le
资本市场	zi ben shi chang
公共服务	gong gong fu wu
大学里	da xue li
你晚上	ni wan shang
空气中	kong qi zhong
吓死了	xia si le
美人鱼	mei ren yu
从那里	cong na li
我比较	wo bi jiao
但对于	dan dui yu
充足的	chong zu de
比较少	bi jiao shao
米歇尔	mi xie er
查一下	cha yi xia
温州市	wen zhou shi
不会去	bu hui qu
毫无意义	hao wu yi yi
要是不	yao shi bu
开开心心的	kai kai xin xin de
依法行政	yi fa xing zheng
去旅行	qu lv xing
恐怖片	kong bu pian
好像没有	hao xiang mei you
第一家	di yi jia
城市建设	cheng shi jian she
我都不敢	wo dou bu gan
一起做	yi qi zuo
我的生日	wo de sheng ri
买回来	mai hui lai
迪士尼	di shi ni
陪着你	pei zhe ni
我老了	wo lao le
单位名称	dan wei ming cheng
解决不了	jie jue bu liao
要回家	yao hui jia
谢谢关心	xie xie guan xin
催化剂	cui hua ji
吐出来	tu chu lai
听不见	ting bu jian
位置的	wei zhi de
可以给你	ke yi gei ni
过完年	guo wan nian
大企业	da qi ye
不早说	bu zao shuo
商品型号	shang pin xing hao
招聘职位	zhao pin zhi wei
照相机	zhao xiang ji
这些孩子	zhe xie hai zi
青岛市	qing dao shi
带过来	dai guo lai
较多的	jiao duo de
被自己	bei zi ji
有很多的	you hen duo de
发送到	fa song dao
辛苦你了	xin ku ni le
特别是在	te bie shi zai
别的东西	bie de dong xi
从头到尾	cong tou dao wei
我一直都在	wo yi zhi dou zai
第二十五条	di er shi wu tiao
发生变化	fa sheng bian hua
还是好	hai shi hao
我在找	wo zai zhao
孙悟空	sun wu kong
我要回	wo yao hui
高质量	gao zhi liang
就像个	jiu xiang ge
传统文化	chuan tong wen hua
小日子	xiao ri zi
不能有	bu neng you
经营理念	jing ying li nian
做什么呢	zuo shen me ne
连锁店	lian suo dian
"""
}
