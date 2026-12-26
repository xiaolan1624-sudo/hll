#import "DAIVideoMetaLabel.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAISafeHook.h"
#import "DAIVideoExtractor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>
#import <string.h>

static const char kDAIAssocTapAttachedKey = 0;
static const char kDAIAssocFormattedMetaKey = 0;
static const char kDAIAssocReconfirmPendingKey = 0;
static BOOL gVideoMetaInstalled = NO;
static os_unfair_lock gVideoMetaLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSString *> *gVideoMetaHookLogs = nil;
static NSHashTable<id> *gActiveTimestampElements = nil;
static __weak id gLastRenderedAwemeModel = nil;

static void DAIVMInitOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gVideoMetaHookLogs = [NSMutableArray array];
        gActiveTimestampElements = [NSHashTable weakObjectsHashTable];
    });
}

static void DAIVMLogHook(NSString *clsName, NSString *selName, BOOL ok, NSString *detail) {
    DAIVMInitOnce();
    os_unfair_lock_lock(&gVideoMetaLock);
    [gVideoMetaHookLogs addObject:[NSString stringWithFormat:@"%@ %@.%@ %@", ok ? @"✅" : @"⚪", clsName, selName, detail ?: @""]];
    os_unfair_lock_unlock(&gVideoMetaLock);
}

#pragma mark - Safe Dynamic Property Readers (respondsToSelector: + @try/@catch)

static id DAIVMKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if ([obj isKindOfClass:[NSDictionary class]]) {
        return ((NSDictionary *)obj)[key];
    }
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *DAIVMStr(id v) {
    if ([v isKindOfClass:[NSString class]]) {
        return [(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    if ([v isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)v stringValue];
    }
    return @"";
}

static long long DAIVMLong(id v) {
    if ([v respondsToSelector:@selector(longLongValue)]) return [v longLongValue];
    return 0;
}

#pragma mark - Built-In China Province / City / District Adcode Mapping Table

static NSDictionary<NSString *, NSString *> *DAIVMProvinceTable(void) {
    static NSDictionary<NSString *, NSString *> *t = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        t = @{
            @"11": @"北京", @"12": @"天津", @"13": @"河北", @"14": @"山西", @"15": @"内蒙古",
            @"21": @"辽宁", @"22": @"吉林", @"23": @"黑龙江",
            @"31": @"上海", @"32": @"江苏", @"33": @"浙江", @"34": @"安徽", @"35": @"福建", @"36": @"江西", @"37": @"山东",
            @"41": @"河南", @"42": @"湖北", @"43": @"湖南", @"44": @"广东", @"45": @"广西", @"46": @"海南",
            @"50": @"重庆", @"51": @"四川", @"52": @"贵州", @"53": @"云南", @"54": @"西藏",
            @"61": @"陕西", @"62": @"甘肃", @"63": @"青海", @"64": @"宁夏", @"65": @"新疆",
            @"71": @"台湾", @"81": @"香港", @"82": @"澳门"
        };
    });
    return t;
}

static NSDictionary<NSString *, NSString *> *DAIVMCityTable(void) {
    static NSDictionary<NSString *, NSString *> *t = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        t = @{
            // 河北
            @"1301": @"石家庄", @"1302": @"唐山", @"1303": @"秦皇岛", @"1304": @"邯郸", @"1305": @"邢台",
            @"1306": @"保定", @"1307": @"张家口", @"1308": @"承德", @"1309": @"沧州", @"1310": @"廊坊", @"1311": @"衡水",
            // 山西
            @"1401": @"太原", @"1402": @"大同", @"1403": @"阳泉", @"1404": @"长治", @"1405": @"晋城",
            @"1406": @"朔州", @"1407": @"晋中", @"1408": @"运城", @"1409": @"忻州", @"1410": @"临汾", @"1411": @"吕梁",
            // 内蒙古
            @"1501": @"呼和浩特", @"1502": @"包头", @"1503": @"乌海", @"1504": @"赤峰", @"1505": @"通辽",
            @"1506": @"鄂尔多斯", @"1507": @"呼伦贝尔", @"1508": @"巴彦淖尔", @"1509": @"乌兰察布",
            @"1522": @"兴安盟", @"1525": @"锡林郭勒盟", @"1529": @"阿拉善盟",
            // 辽宁
            @"2101": @"沈阳", @"2102": @"大连", @"2103": @"鞍山", @"2104": @"抚顺", @"2105": @"本溪",
            @"2106": @"丹东", @"2107": @"锦州", @"2108": @"营口", @"2109": @"阜新", @"2110": @"辽阳",
            @"2111": @"盘锦", @"2112": @"铁岭", @"2113": @"朝阳", @"2114": @"葫芦岛",
            // 吉林
            @"2201": @"长春", @"2202": @"吉林", @"2203": @"四平", @"2204": @"辽源", @"2205": @"通化",
            @"2206": @"白山", @"2207": @"松原", @"2208": @"白城", @"2224": @"延边",
            // 黑龙江
            @"2301": @"哈尔滨", @"2302": @"齐齐哈尔", @"2303": @"鸡西", @"2304": @"鹤岗", @"2305": @"双鸭山",
            @"2306": @"大庆", @"2307": @"伊春", @"2308": @"佳木斯", @"2309": @"七台河", @"2310": @"牡丹江",
            @"2311": @"黑河", @"2312": @"绥化", @"2327": @"大兴安岭",
            // 江苏
            @"3201": @"南京", @"3202": @"无锡", @"3203": @"徐州", @"3204": @"常州", @"3205": @"苏州",
            @"3206": @"南通", @"3207": @"连云港", @"3208": @"淮安", @"3209": @"盐城", @"3210": @"扬州",
            @"3211": @"镇江", @"3212": @"泰州", @"3213": @"宿迁",
            // 浙江
            @"3301": @"杭州", @"3302": @"宁波", @"3303": @"温州", @"3304": @"嘉兴", @"3305": @"湖州",
            @"3306": @"绍兴", @"3307": @"金华", @"3308": @"衢州", @"3309": @"舟山", @"3310": @"台州", @"3311": @"丽水",
            // 安徽
            @"3401": @"合肥", @"3402": @"芜湖", @"3403": @"蚌埠", @"3404": @"淮南", @"3405": @"马鞍山",
            @"3406": @"淮北", @"3407": @"铜陵", @"3408": @"安庆", @"3410": @"黄山", @"3411": @"滁州",
            @"3412": @"阜阳", @"3413": @"宿州", @"3415": @"六安", @"3416": @"亳州", @"3417": @"池州", @"3418": @"宣城",
            // 福建
            @"3501": @"福州", @"3502": @"厦门", @"3503": @"莆田", @"3504": @"三明", @"3505": @"泉州",
            @"3506": @"漳州", @"3507": @"南平", @"3508": @"龙岩", @"3509": @"宁德",
            // 江西
            @"3601": @"南昌", @"3602": @"景德镇", @"3603": @"萍乡", @"3604": @"九江", @"3605": @"新余",
            @"3606": @"鹰潭", @"3607": @"赣州", @"3608": @"吉安", @"3609": @"宜春", @"3610": @"抚州", @"3611": @"上饶",
            // 山东
            @"3701": @"济南", @"3702": @"青岛", @"3703": @"淄博", @"3704": @"枣庄", @"3705": @"东营",
            @"3706": @"烟台", @"3707": @"潍坊", @"3708": @"济宁", @"3709": @"泰安", @"3710": @"威海",
            @"3711": @"日照", @"3713": @"临沂", @"3714": @"德州", @"3715": @"聊城", @"3716": @"滨州", @"3717": @"菏泽",
            // 河南
            @"4101": @"郑州", @"4102": @"开封", @"4103": @"洛阳", @"4104": @"平顶山", @"4105": @"安阳",
            @"4106": @"鹤壁", @"4107": @"新乡", @"4108": @"焦作", @"4109": @"濮阳", @"4110": @"许昌",
            @"4111": @"漯河", @"4112": @"三门峡", @"4113": @"南阳", @"4114": @"商丘", @"4115": @"信阳",
            @"4116": @"周口", @"4117": @"驻马店", @"4190": @"济源",
            // 湖北
            @"4201": @"武汉", @"4202": @"黄石", @"4203": @"十堰", @"4205": @"宜昌", @"4206": @"襄阳",
            @"4207": @"鄂州", @"4208": @"荆门", @"4209": @"孝感", @"4210": @"荆州", @"4211": @"黄冈",
            @"4212": @"咸宁", @"4213": @"随州", @"4228": @"恩施", @"4290": @"省直辖",
            // 湖南
            @"4301": @"长沙", @"4302": @"株洲", @"4303": @"湘潭", @"4304": @"衡阳", @"4305": @"邵阳",
            @"4306": @"岳阳", @"4307": @"常德", @"4308": @"张家界", @"4309": @"益阳", @"4310": @"郴州",
            @"4311": @"永州", @"4312": @"怀化", @"4313": @"娄底", @"4331": @"湘西",
            // 广东
            @"4401": @"广州", @"4402": @"韶关", @"4403": @"深圳", @"4404": @"珠海", @"4405": @"汕头",
            @"4406": @"佛山", @"4407": @"江门", @"4408": @"湛江", @"4409": @"茂名", @"4412": @"肇庆",
            @"4413": @"惠州", @"4414": @"梅州", @"4415": @"汕尾", @"4416": @"河源", @"4417": @"阳江",
            @"4418": @"清远", @"4419": @"东莞", @"4420": @"中山", @"4451": @"潮州", @"4452": @"揭阳", @"4453": @"云浮",
            // 广西
            @"4501": @"南宁", @"4502": @"柳州", @"4503": @"桂林", @"4504": @"梧州", @"4505": @"北海",
            @"4506": @"防城港", @"4507": @"钦州", @"4508": @"贵港", @"4509": @"玉林", @"4510": @"百色",
            @"4511": @"贺州", @"4512": @"河池", @"4513": @"来宾", @"4514": @"崇左",
            // 海南
            @"4601": @"海口", @"4602": @"三亚", @"4603": @"三沙", @"4604": @"儋州",
            // 四川
            @"5101": @"成都", @"5103": @"自贡", @"5104": @"攀枝花", @"5105": @"泸州", @"5106": @"德阳",
            @"5107": @"绵阳", @"5108": @"广元", @"5109": @"遂宁", @"5110": @"内江", @"5111": @"乐山",
            @"5113": @"南充", @"5114": @"眉山", @"5115": @"宜宾", @"5116": @"广安", @"5117": @"达州",
            @"5118": @"雅安", @"5119": @"巴中", @"5120": @"资阳", @"5132": @"阿坝", @"5133": @"甘孜", @"5134": @"凉山",
            // 贵州
            @"5201": @"贵阳", @"5202": @"六盘水", @"5203": @"遵义", @"5204": @"安顺", @"5205": @"毕节",
            @"5206": @"铜仁", @"5223": @"黔西南", @"5226": @"黔东南", @"5227": @"黔南",
            // 云南
            @"5301": @"昆明", @"5303": @"曲靖", @"5304": @"玉溪", @"5305": @"保山", @"5306": @"昭通",
            @"5307": @"丽江", @"5308": @"普洱", @"5309": @"临沧", @"5323": @"楚雄", @"5325": @"红河",
            @"5326": @"文山", @"5328": @"西双版纳", @"5329": @"大理", @"5331": @"德宏", @"5333": @"怒江", @"5334": @"迪庆",
            // 西藏
            @"5401": @"拉萨", @"5402": @"日喀则", @"5403": @"昌都", @"5404": @"林芝", @"5405": @"山南", @"5406": @"那曲", @"5425": @"阿里",
            // 陕西
            @"6101": @"西安", @"6102": @"铜川", @"6103": @"宝鸡", @"6104": @"咸阳", @"6105": @"渭南",
            @"6106": @"延安", @"6107": @"汉中", @"6108": @"榆林", @"6109": @"安康", @"6110": @"商洛",
            // 甘肃
            @"6201": @"兰州", @"6202": @"嘉峪关", @"6203": @"金昌", @"6204": @"白银", @"6205": @"天水",
            @"6206": @"武威", @"6207": @"张掖", @"6208": @"平凉", @"6209": @"酒泉", @"6210": @"庆阳",
            @"6211": @"定西", @"6212": @"陇南", @"6229": @"临夏", @"6230": @"甘南",
            // 青海
            @"6301": @"西宁", @"6302": @"海东", @"6322": @"海北", @"6323": @"黄南", @"6325": @"海南藏族",
            @"6326": @"果洛", @"6327": @"玉树", @"6328": @"海西",
            // 宁夏
            @"6401": @"银川", @"6402": @"石嘴山", @"6403": @"吴忠", @"6404": @"固原", @"6405": @"中卫",
            // 新疆
            @"6501": @"乌鲁木齐", @"6502": @"克拉玛依", @"6504": @"吐鲁番", @"6505": @"哈密", @"6523": @"昌吉",
            @"6527": @"博尔塔拉", @"6528": @"巴音郭楞", @"6529": @"阿克苏", @"6530": @"克孜勒苏", @"6531": @"喀什",
            @"6532": @"和田", @"6540": @"伊犁", @"6542": @"塔城", @"6543": @"阿勒泰"
        };
    });
    return t;
}

static NSDictionary<NSString *, NSString *> *DAIVMDistrictTable(void) {
    static NSDictionary<NSString *, NSString *> *t = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        t = @{
            // 北京
            @"110101": @"东城区", @"110102": @"西城区", @"110105": @"朝阳区", @"110106": @"丰台区",
            @"110107": @"石景山区", @"110108": @"海淀区", @"110109": @"门头沟区", @"110111": @"房山区",
            @"110112": @"通州区", @"110113": @"顺义区", @"110114": @"昌平区", @"110115": @"大兴区",
            @"110116": @"怀柔区", @"110117": @"平谷区", @"110118": @"密云区", @"110119": @"延庆区",
            // 天津
            @"120101": @"和平区", @"120102": @"河东区", @"120103": @"河西区", @"120104": @"南开区",
            @"120105": @"河北区", @"120106": @"红桥区", @"120110": @"东丽区", @"120111": @"西青区",
            @"120112": @"津南区", @"120113": @"北辰区", @"120114": @"武清区", @"120115": @"宝坻区", @"120116": @"滨海新区",
            // 上海
            @"310101": @"黄浦区", @"310104": @"徐汇区", @"310105": @"长宁区", @"310106": @"静安区",
            @"310107": @"普陀区", @"310109": @"虹口区", @"310110": @"杨浦区", @"310112": @"闵行区",
            @"310113": @"宝山区", @"310114": @"嘉定区", @"310115": @"浦东新区", @"310116": @"金山区",
            @"310117": @"松江区", @"310118": @"青浦区", @"310120": @"奉贤区", @"310151": @"崇明区",
            // 重庆核心区
            @"500103": @"渝中区", @"500105": @"江北区", @"500106": @"沙坪坝区", @"500107": @"九龙坡区",
            @"500108": @"南岸区", @"500109": @"北碚区", @"500112": @"渝北区", @"500113": @"巴南区",
            // 杭州
            @"330102": @"上城区", @"330105": @"拱墅区", @"330106": @"西湖区", @"330108": @"滨江区",
            @"330109": @"萧山区", @"330110": @"余杭区", @"330111": @"富阳区", @"330112": @"临安区",
            @"330113": @"临平区", @"330114": @"钱塘区",
            // 广州 / 深圳
            @"440103": @"荔湾区", @"440104": @"越秀区", @"440105": @"海珠区", @"440106": @"天河区",
            @"440111": @"白云区", @"440112": @"黄埔区", @"440113": @"番禺区", @"440114": @"花都区", @"440115": @"南沙区",
            @"440303": @"罗湖区", @"440304": @"福田区", @"440305": @"南山区", @"440306": @"宝安区",
            @"440307": @"龙岗区", @"440308": @"盐田区", @"440309": @"龙华区", @"440310": @"坪山区", @"440311": @"光明区",
            // 南京 / 苏州
            @"320102": @"玄武区", @"320104": @"秦淮区", @"320105": @"建邺区", @"320106": @"鼓楼区",
            @"320111": @"浦口区", @"320113": @"栖霞区", @"320114": @"雨花台区", @"320115": @"江宁区",
            @"320505": @"虎丘区", @"320506": @"吴中区", @"320507": @"相城区", @"320508": @"姑苏区", @"320509": @"吴江区",
            // 成都 / 武汉 / 西安 / 长沙 / 郑州 / 庆阳
            @"510104": @"锦江区", @"510105": @"青羊区", @"510106": @"金牛区", @"510107": @"武侯区",
            @"510108": @"成华区", @"510112": @"龙泉驿区", @"510116": @"双流区",
            @"420102": @"江岸区", @"420103": @"江汉区", @"420104": @"硚口区", @"420105": @"汉阳区",
            @"420106": @"武昌区", @"420107": @"青山区", @"420111": @"洪山区",
            @"610102": @"新城区", @"610103": @"碑林区", @"610104": @"莲湖区", @"610111": @"灞桥区",
            @"610112": @"未央区", @"610113": @"雁塔区", @"610116": @"长安区",
            @"430102": @"芙蓉区", @"430103": @"天心区", @"430104": @"岳麓区", @"430105": @"开福区", @"430111": @"雨花区",
            @"410102": @"中原区", @"410103": @"二七区", @"410104": @"管城回族区", @"410105": @"金水区",
            @"621002": @"西峰区", @"621021": @"庆城县", @"621022": @"环县", @"621023": @"华池县",
            @"621024": @"合水县", @"621025": @"正宁县", @"621026": @"宁县", @"621027": @"镇原县"
        };
    });
    return t;
}

static BOOL DAIVMIsSixDigitCode(NSString *s) {
    if (s.length != 6) return NO;
    for (NSUInteger i = 0; i < 6; i++) {
        unichar ch = [s characterAtIndex:i];
        if (ch < '0' || ch > '9') return NO;
    }
    return YES;
}

static void DAIVMDecodeAdcode(NSString *code, NSString **outProv, NSString **outCity, NSString **outDist) {
    if (!DAIVMIsSixDigitCode(code)) return;
    NSString *p2 = [code substringToIndex:2];
    NSString *p4 = [code substringToIndex:4];
    NSString *prov = DAIVMProvinceTable()[p2];
    NSString *city = DAIVMCityTable()[p4];
    NSString *dist = ![code hasSuffix:@"00"] ? DAIVMDistrictTable()[code] : nil;
    if (prov.length > 0 && outProv && (!*outProv || (*outProv).length == 0)) *outProv = prov;
    if (city.length > 0 && outCity && (!*outCity || (*outCity).length == 0)) *outCity = city;
    if (dist.length > 0 && outDist && (!*outDist || (*outDist).length == 0)) *outDist = dist;
}

static NSString *DAIVMNormalizeRegionToken(NSString *raw, BOOL keepDistrictSuffix) {
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"IP属地：" withString:@""];
    s = [s stringByReplacingOccurrencesOfString:@"IP属地:" withString:@""];
    s = [s stringByReplacingOccurrencesOfString:@"发布于" withString:@""];
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0 || [s isEqualToString:@"中国"] || [s isEqualToString:@"未知"] || [s isEqualToString:@"0"]) return @"";

    if (!keepDistrictSuffix && s.length > 2) {
        for (NSString *suf in @[@"维吾尔自治区", @"回族自治区", @"壮族自治区", @"特别行政区", @"自治区", @"自治州", @"地区", @"省", @"市"]) {
            if ([s hasSuffix:suf] && s.length > suf.length + 1) {
                s = [s substringToIndex:s.length - suf.length];
                break;
            }
        }
    }
    return s;
}

static NSString *DAIVMFormatExactTime(long long epoch) {
    if (epoch <= 0) return @"";
    if (epoch > 100000000000LL) epoch /= 1000LL; // 13-digit ms -> 10-digit sec
    NSDate *dt = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)epoch];
    static NSDateFormatter *sDF = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sDF = [[NSDateFormatter alloc] init];
        sDF.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        sDF.timeZone = [NSTimeZone localTimeZone];
    });
    return [sDF stringFromDate:dt] ?: @"";
}

static NSString *DAIVMBuildLocationStringForAweme(id aweme) {
    if (!aweme) return @"";

    NSString *prov = @"";
    NSString *city = @"";
    NSString *dist = @"";
    NSString *poiName = @"";

    // Priority 1: poiInfo.addressInfo & poiInfo.poiName
    id poi = DAIVMKVC(aweme, @"poiInfo") ?: DAIVMKVC(aweme, @"poi_info");
    if (poi) {
        poiName = DAIVMStr(DAIVMKVC(poi, @"poiName") ?: DAIVMKVC(poi, @"poi_name") ?: DAIVMKVC(poi, @"name"));
        id addr = DAIVMKVC(poi, @"addressInfo") ?: DAIVMKVC(poi, @"address_info");
        if (addr) {
            NSString *ap = DAIVMNormalizeRegionToken(DAIVMStr(DAIVMKVC(addr, @"province")), NO);
            NSString *ac = DAIVMNormalizeRegionToken(DAIVMStr(DAIVMKVC(addr, @"city")), NO);
            NSString *ad = DAIVMNormalizeRegionToken(DAIVMStr(DAIVMKVC(addr, @"district")), YES);
            if (ap.length > 0) prov = ap;
            if (ac.length > 0) city = ac;
            if (ad.length > 0) dist = ad;
            for (NSString *ck in @[@"adcode", @"cityCode", @"city_code"]) {
                NSString *code = DAIVMStr(DAIVMKVC(addr, ck));
                if (DAIVMIsSixDigitCode(code)) DAIVMDecodeAdcode(code, &prov, &city, &dist);
            }
        }
        NSString *pCode = DAIVMStr(DAIVMKVC(poi, @"cityCode") ?: DAIVMKVC(poi, @"adcode"));
        if (DAIVMIsSixDigitCode(pCode)) DAIVMDecodeAdcode(pCode, &prov, &city, &dist);
    }

    // Priority 2: aweme.city / cityCode / adcode / district
    for (NSString *ck in @[@"adcode", @"cityCode", @"city_code", @"city"]) {
        NSString *v = DAIVMStr(DAIVMKVC(aweme, ck));
        if (v.length == 0) continue;
        if (DAIVMIsSixDigitCode(v)) {
            DAIVMDecodeAdcode(v, &prov, &city, &dist);
        } else if ([ck isEqualToString:@"city"] && city.length == 0) {
            NSString *nc = DAIVMNormalizeRegionToken(v, NO);
            if (nc.length > 0) city = nc;
        }
    }
    if (dist.length == 0) {
        NSString *rawDist = DAIVMNormalizeRegionToken(DAIVMStr(DAIVMKVC(aweme, @"district")), YES);
        if (rawDist.length > 0) dist = rawDist;
    }

    // Priority 3: Fallback ipAttribution (clean & deduplicate)
    NSString *ipAttr = @"";
    for (NSString *ik in @[@"ipAttribution", @"ip_attribution", @"ipLocation", @"ip_location"]) {
        NSString *v = DAIVMNormalizeRegionToken(DAIVMStr(DAIVMKVC(aweme, ik)), NO);
        if (v.length > 0) { ipAttr = v; break; }
    }

    // Assemble deduplicated administrative hierarchy
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    void (^appendUnique)(NSString *) = ^(NSString *tok) {
        if (tok.length == 0) return;
        for (NSString *existing in parts) {
            if ([existing isEqualToString:tok] || [existing containsString:tok] || [tok containsString:existing]) {
                return;
            }
        }
        [parts addObject:tok];
    };

    if (prov.length > 0) appendUnique(prov);
    else if (ipAttr.length > 0) appendUnique(ipAttr);
    if (city.length > 0) appendUnique(city);
    if (dist.length > 0) appendUnique(dist);
    if (parts.count == 0 && ipAttr.length > 0) appendUnique(ipAttr);

    NSString *regionStr = [parts componentsJoinedByString:@" "];
    if (poiName.length > 0) {
        if (regionStr.length > 0 && ![regionStr containsString:poiName]) {
            return [NSString stringWithFormat:@"%@ · %@", regionStr, poiName];
        }
        if (regionStr.length == 0) return poiName;
    }
    return regionStr;
}

#pragma mark - Tap-To-Copy Gesture Target & Native Borderless Label

@interface DAIVideoMetaTapHandler : NSObject
+ (instancetype)shared;
- (void)handleLabelTap:(UITapGestureRecognizer *)gr;
@end

static void DAIVMShowCopyToast(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [DAIVideoExtractor activeKeyWindow];
        if (!win) return;
        UILabel *t = [[UILabel alloc] init];
        t.text = @"已复制";
        t.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        t.textColor = [UIColor whiteColor];
        t.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.86];
        t.textAlignment = NSTextAlignmentCenter;
        t.layer.cornerRadius = 12.0;
        t.clipsToBounds = YES;
        CGFloat w = 84.0, h = 32.0;
        t.frame = CGRectMake(floor((win.bounds.size.width - w) * 0.5), MAX(36.0, win.safeAreaInsets.top) + 18.0, w, h);
        t.alpha = 0.0;
        [win addSubview:t];
        [win bringSubviewToFront:t];
        [UIView animateWithDuration:0.16 animations:^{ t.alpha = 1.0; } completion:^(BOOL f) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.20 animations:^{ t.alpha = 0.0; } completion:^(BOOL f2) {
                    [t removeFromSuperview];
                }];
            });
        }];
    });
}

@implementation DAIVideoMetaTapHandler
+ (instancetype)shared {
    static DAIVideoMetaTapHandler *h = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ h = [[DAIVideoMetaTapHandler alloc] init]; });
    return h;
}
- (void)handleLabelTap:(UITapGestureRecognizer *)gr {
    if (![gr.view isKindOfClass:[UILabel class]]) return;
    NSString *txt = ((UILabel *)gr.view).text;
    if (txt.length > 0) {
        [UIPasteboard generalPasteboard].string = txt;
        DAIVMShowCopyToast();
    }
}
@end

#pragma mark - 100% Native AWEPlayInteractionTimestampElement Styling (Exact Same Hook as Reference!)

static void DAIVMApplyOurTypographyToLabel(UILabel *lbl) {
    if (!lbl) return;
    lbl.backgroundColor = [UIColor clearColor];
    lbl.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    lbl.textColor = [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:0.68];
    lbl.numberOfLines = 1;
    lbl.lineBreakMode = NSLineBreakByTruncatingTail;
    lbl.layer.shadowColor = [UIColor blackColor].CGColor;
    lbl.layer.shadowOffset = CGSizeMake(0.0, 0.8);
    lbl.layer.shadowRadius = 1.6;
    lbl.layer.shadowOpacity = 0.58;
    lbl.layer.masksToBounds = NO;
    lbl.userInteractionEnabled = YES;
    if (![objc_getAssociatedObject(lbl, &kDAIAssocTapAttachedKey) boolValue]) {
        objc_setAssociatedObject(lbl, &kDAIAssocTapAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:[DAIVideoMetaTapHandler shared] action:@selector(handleLabelTap:)];
        [lbl addGestureRecognizer:tap];
    }
}

static void DAIVMPatchTimestampElementLabel(id elem, UILabel *label) {
    if (!elem || ![label isKindOfClass:[UILabel class]]) return;
    DAIVMInitOnce();
    [gActiveTimestampElements addObject:elem];
    if (![DAIConfig shared].videoMetaLabelEnabled) return;

    id model = DAIVMKVC(elem, @"model") ?: DAIVMKVC(elem, @"data") ?: DAIVMKVC(elem, @"awemeModel");
    if (!model) return;
    NSString *formatted = [DAIVideoMetaLabel formattedMetaTextForAwemeModel:model];
    if (formatted.length == 0) return;

    gLastRenderedAwemeModel = model;
    DAIVMApplyOurTypographyToLabel(label);
    if (![label.text isEqualToString:formatted]) {
        label.text = formatted;
    }

    // Re-confirm once on next runloop tick (deduped so repeated getter calls don't spam main queue!)
    if (![objc_getAssociatedObject(label, &kDAIAssocReconfirmPendingKey) boolValue]) {
        objc_setAssociatedObject(label, &kDAIAssocReconfirmPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UILabel *wLbl = label;
        __weak id wElem = elem;
        dispatch_async(dispatch_get_main_queue(), ^{
            UILabel *sLbl = wLbl;
            if (sLbl) objc_setAssociatedObject(sLbl, &kDAIAssocReconfirmPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            id sElem = wElem;
            if (!sLbl || !sElem || ![DAIConfig shared].videoMetaLabelEnabled) return;
            id curModel = DAIVMKVC(sElem, @"model") ?: DAIVMKVC(sElem, @"data") ?: DAIVMKVC(sElem, @"awemeModel");
            NSString *curFmt = [DAIVideoMetaLabel formattedMetaTextForAwemeModel:curModel];
            if (curFmt.length > 0) {
                DAIVMApplyOurTypographyToLabel(sLbl);
                if (![sLbl.text isEqualToString:curFmt]) {
                    sLbl.text = curFmt;
                }
            }
        });
    }
}

#pragma mark - Settings & Field Debug VC (发布时间与属地)

@interface DAIVideoMetaSettingsVC : UITableViewController
@end

@implementation DAIVideoMetaSettingsVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"发布时间与属地";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = [DAITheme cardBg];
    cell.tintColor = [DAITheme amberAccent];
    if ([cell.accessoryView isKindOfClass:[UISwitch class]]) {
        ((UISwitch *)cell.accessoryView).onTintColor = [DAITheme amberAccent];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        UITableViewHeaderFooterView *hf = (UITableViewHeaderFooterView *)view;
        hf.textLabel.textColor = [DAITheme amberLightText];
        hf.textLabel.font = [UIFont boldSystemFontOfSize:12.5];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        ((UITableViewHeaderFooterView *)view).textLabel.textColor = [DAITheme secondaryText];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"显示开关" : @"当前抖音 / 41.6.0 原始字段校准";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"固定显示在底部进度条正上方，自动上移作者名与文案；无边框柔和浅灰白字体，精确到秒（YYYY-MM-DD HH:mm:ss）+ IP 属地/省市区定位（内置全国 adcode 映射表，零额外联网）；轻点该行可一键复制。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"显示精确发布时间与 IP 属地";
        c.textLabel.textColor = [DAITheme primaryText];
        c.detailTextLabel.text = @"固定底部位置 · YYYY-MM-DD HH:mm:ss  IP属地：省 市";
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.imageView.image = [DAITheme amberSymbol:@"clock.badge.checkmark.fill" tint:[DAITheme amberAccent]];
        c.accessoryView = [DAITheme amberSwitchOn:cfg.videoMetaLabelEnabled target:self action:@selector(toggleEnabled:)];
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"🔍 查看当前视频原始时间 / 定位字段";
    c.textLabel.textColor = [DAITheme emeraldAccent];
    c.imageView.image = [DAITheme amberSymbol:@"location.magnifyingglass" tint:[DAITheme emeraldAccent]];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)toggleEnabled:(UISwitch *)sw {
    [DAIConfig shared].videoMetaLabelEnabled = sw.on;
    [DAIVideoMetaLabel refreshAllVisibleLabels];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        NSString *rep = [DAIVideoMetaLabel currentVideoRawFieldDebugReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"当前视频原始时间/定位字段" message:rep preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制字段信息" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = rep;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - Public API

@implementation DAIVideoMetaLabel

+ (void)install {
    if (gVideoMetaInstalled) return;
    gVideoMetaInstalled = YES;
    DAIVMInitOnce();

    // EXACT 40.6.0 Native Douyin Hooks:
    // 1. +[AWEPlayInteractionTimestampElement shouldActiveWithData:context:] -> return YES when enabled!
    // 2. -[AWEPlayInteractionTimestampElement timestampLabel] -> set exact-to-second time + IP with our 12pt font!
    Class tsCls = NSClassFromString(@"AWEPlayInteractionTimestampElement");
    if (tsCls) {
        SEL sActive = NSSelectorFromString(@"shouldActiveWithData:context:");
        Method mActive = class_getClassMethod(tsCls, sActive);
        if (mActive) {
            __block IMP origActive = method_getImplementation(mActive);
            IMP replActive = imp_implementationWithBlock(^BOOL(id selfCls, id dataArg, id ctxArg) {
                if ([DAIConfig shared].videoMetaLabelEnabled) {
                    return YES;
                }
                return origActive ? ((BOOL (*)(id, SEL, id, id))origActive)(selfCls, sActive, dataArg, ctxArg) : NO;
            });
            IMP actual = DAISafeSwizzle(tsCls, sActive, YES, 'B', "@@", replActive);
            if (actual) {
                origActive = actual;
                DAIVMLogHook(@"AWEPlayInteractionTimestampElement", @"+shouldActiveWithData:context:", YES, @"(原生槽位自动上移文案)");
            } else {
                imp_removeBlock(replActive);
            }
        }

        SEL sLbl = NSSelectorFromString(@"timestampLabel");
        Method mLbl = class_getInstanceMethod(tsCls, sLbl);
        if (mLbl) {
            __block IMP origLbl = method_getImplementation(mLbl);
            IMP replLbl = imp_implementationWithBlock(^id(id selfObj) {
                id lbl = origLbl ? ((id (*)(id, SEL))origLbl)(selfObj, sLbl) : nil;
                if ([lbl isKindOfClass:[UILabel class]]) {
                    DAIVMPatchTimestampElementLabel(selfObj, (UILabel *)lbl);
                }
                return lbl;
            });
            IMP actual = DAISafeSwizzle(tsCls, sLbl, NO, '@', "", replLbl);
            if (actual) {
                origLbl = actual;
                DAIVMLogHook(@"AWEPlayInteractionTimestampElement", @"-timestampLabel", YES, @"(精确到秒+属地+12pt浅灰字)");
            } else {
                imp_removeBlock(replLbl);
            }
        }
    }
}

+ (nullable id)lastRenderedAwemeModel {
    return gLastRenderedAwemeModel;
}

+ (void)refreshAllVisibleLabels {
    dispatch_async(dispatch_get_main_queue(), ^{
        DAIVMInitOnce();
        BOOL on = [DAIConfig shared].videoMetaLabelEnabled;
        for (id elem in gActiveTimestampElements.allObjects) {
            UIView *v = [elem isKindOfClass:[UIViewController class]] ? ((UIViewController *)elem).viewIfLoaded : DAIVMKVC(elem, @"view");
            if (!on) {
                if ([v isKindOfClass:[UIView class]]) v.hidden = YES;
            } else {
                if ([v isKindOfClass:[UIView class]]) v.hidden = NO;
                SEL sLbl = NSSelectorFromString(@"timestampLabel");
                if ([elem respondsToSelector:sLbl]) {
                    @try { (void)((id (*)(id, SEL))objc_msgSend)(elem, sLbl); } @catch (NSException *e) {}
                }
            }
        }
    });
}

+ (NSString *)formattedMetaTextForAwemeModel:(nullable id)aweme {
    if (!aweme) return @"";
    NSString *cached = objc_getAssociatedObject(aweme, &kDAIAssocFormattedMetaKey);
    if ([cached isKindOfClass:[NSString class]]) return cached;

    long long cTime = DAIVMLong(DAIVMKVC(aweme, @"createTime") ?: DAIVMKVC(aweme, @"create_time") ?: DAIVMKVC(aweme, @"publishTime"));
    NSString *timeStr = DAIVMFormatExactTime(cTime);
    NSString *locStr = DAIVMBuildLocationStringForAweme(aweme);

    NSString *result = @"";
    if (timeStr.length > 0 && locStr.length > 0) {
        result = [NSString stringWithFormat:@"%@  IP属地：%@", timeStr, locStr];
    } else if (timeStr.length > 0) {
        result = timeStr;
    } else if (locStr.length > 0) {
        result = [NSString stringWithFormat:@"IP属地：%@", locStr];
    }
    if (result.length > 0) {
        objc_setAssociatedObject(aweme, &kDAIAssocFormattedMetaKey, result, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    return result;
}

+ (NSString *)summaryTextForCurrentConfig {
    return [DAIConfig shared].videoMetaLabelEnabled
        ? @"已开启 · 底部固定位置精确到秒 + IP属地"
        : @"已关闭 · 精确到秒发布时间 + IP属地/定位";
}

+ (NSString *)currentVideoRawFieldDebugReport {
    DAIVMInitOnce();
    DAIVideoContext *ctx = [DAIVideoExtractor extractMetadataOnlyContext];
    id aweme = ctx.rawAwemeModel ?: gLastRenderedAwemeModel;

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"%@ v%@ · 当前视频原始时间/定位字段\n", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [out appendString:@"====================================\n"];
    if (!aweme) {
        [out appendString:@"未获取到当前视频 AWEAwemeModel（请先在首页播放任意视频后查看）\n"];
    } else {
        long long cTime = DAIVMLong(DAIVMKVC(aweme, @"createTime") ?: DAIVMKVC(aweme, @"create_time"));
        NSString *ipAttr = DAIVMStr(DAIVMKVC(aweme, @"ipAttribution") ?: DAIVMKVC(aweme, @"ip_attribution"));
        NSString *city = DAIVMStr(DAIVMKVC(aweme, @"city"));
        NSString *cityCode = DAIVMStr(DAIVMKVC(aweme, @"cityCode") ?: DAIVMKVC(aweme, @"city_code"));
        NSString *adcode = DAIVMStr(DAIVMKVC(aweme, @"adcode"));
        NSString *district = DAIVMStr(DAIVMKVC(aweme, @"district"));
        id poi = DAIVMKVC(aweme, @"poiInfo") ?: DAIVMKVC(aweme, @"poi_info");
        NSString *poiName = poi ? DAIVMStr(DAIVMKVC(poi, @"poiName") ?: DAIVMKVC(poi, @"name")) : @"";
        id addr = poi ? (DAIVMKVC(poi, @"addressInfo") ?: DAIVMKVC(poi, @"address_info")) : nil;
        NSString *aProv = addr ? DAIVMStr(DAIVMKVC(addr, @"province")) : @"";
        NSString *aCity = addr ? DAIVMStr(DAIVMKVC(addr, @"city")) : @"";
        NSString *aDist = addr ? DAIVMStr(DAIVMKVC(addr, @"district")) : @"";
        NSString *aAddr = addr ? DAIVMStr(DAIVMKVC(addr, @"address")) : @"";
        NSString *aCode = addr ? DAIVMStr(DAIVMKVC(addr, @"adcode") ?: DAIVMKVC(addr, @"cityCode")) : @"";

        [out appendFormat:@"模型类：%@\n", NSStringFromClass([aweme class])];
        [out appendFormat:@"createTime：%lld -> %@\n", cTime, DAIVMFormatExactTime(cTime)];
        [out appendFormat:@"ipAttribution：%@\n", ipAttr.length > 0 ? ipAttr : @"(空)"];
        [out appendFormat:@"city：%@ · cityCode：%@ · adcode：%@ · district：%@\n",
         city.length > 0 ? city : @"(空)",
         cityCode.length > 0 ? cityCode : @"(空)",
         adcode.length > 0 ? adcode : @"(空)",
         district.length > 0 ? district : @"(空)"];
        [out appendFormat:@"poiInfo.poiName：%@\n", poiName.length > 0 ? poiName : @"(空)"];
        [out appendFormat:@"addressInfo：省=%@ / 市=%@ / 区=%@ / 址=%@ / 码=%@\n",
         aProv.length > 0 ? aProv : @"-",
         aCity.length > 0 ? aCity : @"-",
         aDist.length > 0 ? aDist : @"-",
         aAddr.length > 0 ? aAddr : @"-",
         aCode.length > 0 ? aCode : @"-"];
        [out appendFormat:@"最终拼接效果：\n%@\n", [self formattedMetaTextForAwemeModel:aweme]];
    }
    os_unfair_lock_lock(&gVideoMetaLock);
    [out appendFormat:@"已挂载当前抖音 / 41.6.0 节点 (%lu 项)：\n", (unsigned long)gVideoMetaHookLogs.count];
    for (NSString *l in gVideoMetaHookLogs) [out appendFormat:@"%@\n", l];
    os_unfair_lock_unlock(&gVideoMetaLock);
    return out;
}

+ (UIViewController *)createSettingsViewController {
    return [[DAIVideoMetaSettingsVC alloc] init];
}

@end
