#import "DAISettingsController.h"
#import "DAIConfig.h"
#import "DAITheme.h"
#import "DAIApiClient.h"
#import "DAIVideoExtractor.h"
#import "DAIFloatingCard.h"
#import "DAIFloatingButton.h"
#import "DAINoticeView.h"
#import "DAIFollowCleaner.h"
#import "DAIMusicRecognizer.h"
#import "DAIJokerProfile.h"
#import "DAIPlaybackEnhance.h"
#import "DAIRecallGuard.h"
#import "DAIMediaSaver.h"
#import "DAIWorkInspector.h"
#import "DAILiveLocalGift.h"
#import "DAIConfirmGuard.h"
#import "DAIAutoSpark.h"
#import "DAIVideoMetaLabel.h"
#import "DAIMiniAppAdSkip.h"
#import "DAITopBarCleaner.h"
#import "DAICacheCleaner.h"
#import "DAIUpdateChecker.h"
#import "DAIGlassTheme.h"

static UIColor *DAIAccentTeal(void) {
    return [DAITheme amberAccent];
}

static UIImage *DAISymbolImage(NSString *name, UIColor *tint) {
    return [DAITheme amberSymbol:name tint:(tint ?: [DAITheme amberAccent])];
}

#pragma mark - Base Amber-Charcoal TableViewController (温暖活力琥珀风)

@interface DAIAmberBaseTableViewController : UITableViewController
@end

@implementation DAIAmberBaseTableViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [DAITheme applyAmberStyleToViewController:self];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = [DAITheme cardBg];
    cell.tintColor = [DAITheme amberAccent];
    UIView *selBg = [[UIView alloc] init];
    selBg.backgroundColor = [DAITheme cardHighlightBg];
    cell.selectedBackgroundView = selBg;
    if ([cell.accessoryView isKindOfClass:[UISwitch class]]) {
        UISwitch *sw = (UISwitch *)cell.accessoryView;
        sw.onTintColor = [DAITheme amberAccent];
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
        UITableViewHeaderFooterView *hf = (UITableViewHeaderFooterView *)view;
        hf.textLabel.textColor = [DAITheme secondaryText];
    }
}

@end

static NSString *DAIKeyGuideTextForProvider(DAIProvider provider) {
    if (provider == DAIProviderDeepSeek) {
        return @"【新手配置必读 · DeepSeek】\n"
               @"• 官方 Key：前往 platform.deepseek.com 申请（sk- 开头），Base URL 保持默认「DeepSeek 官方接口」，国内直连无需 VPN。\n"
               @"• 中转站 Key：如果用的是第三方中转站，需将 Base URL 改为中转站提供的网址（如 https://xxx.com/v1）。\n"
               @"• 选型建议：deepseek-flash 支持识图，deepseek-v4-pro 适合纯文案深度精修。";
    }
    if (provider == DAIProviderGemini) {
        return @"【新手配置必读 · Google Gemini】\n"
               @"• 官方 Key（AIza... 开头）：在 Google AI Studio 免费/付费申请，Base URL 选「Google 官方原生接口」、关闭下方「OpenAI 兼容格式」（支持直传完整视频流听口播）。国内直连需挂海外非港澳节点 VPN（美/日/新/台）。\n"
               @"• 中转站 Key（sk-... 开头）：将 Base URL 改为中转站地址，并务必打开下方「OpenAI 兼容格式（中转站）」开关，通常免 VPN 即可直连。\n"
               @"• 注意：DeepSeek / OpenAI 的 Key 不能直接拿来连 Google 官方地址。";
    }
    return @"【新手配置必读 · OpenAI GPT】\n"
           @"• 官方 Key（sk-proj-... 开头）：在 platform.openai.com 申请，Base URL 保持「OpenAI 官方接口」，国内需挂非港澳节点 VPN（美/日/新/台）。\n"
           @"• 中转站 Key（sk-... 开头）：将 Base URL 改为中转站给你的地址（插件会自动补齐 /v1/chat/completions），多数国内中转免 VPN 直连。\n"
           @"• 注意：哪家平台申请的 Key 就必须配哪家平台的 Base URL，混配会报 401。";
}

#pragma mark - 1. Model Picker (Key Guide Banner + Strength Descending + Online Fetch + Custom)

@interface DAIModelPickerViewController : DAIAmberBaseTableViewController
@property (nonatomic, assign) DAIProvider provider;
@property (nonatomic, copy, nullable) void (^onSelected)(void);
@property (nonatomic, strong) NSArray<DAIModelOption *> *presets;
@property (nonatomic, strong) NSArray<NSString *> *fetchedModels;
@property (nonatomic, assign) BOOL isFetching;
@end

@implementation DAIModelPickerViewController

- (instancetype)initWithProvider:(DAIProvider)provider {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _provider = provider;
        _presets = [DAIConfig presetModelsForProvider:provider];
        _fetchedModels = [[DAIConfig shared] cachedFetchedModelsForProvider:provider];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [NSString stringWithFormat:@"%@ 模型选择", [DAIConfig shortNameForProvider:self.provider]];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 4; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"API Key 与接口配置说明";
    if (section == 1) return @"快捷操作";
    if (section == 2) return @"内置全系模型（按强度由强到弱 · 括号为适合视频类型）";
    return self.fetchedModels.count > 0 ? [NSString stringWithFormat:@"接口在线拉取的模型 (%lu 个)", (unsigned long)self.fetchedModels.count] : nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) {
        if (self.provider == DAIProviderGemini) {
            return @"Gemini 优势：原生支持听完整口播 + 看完整视频流，最适合科普教程、口播讲解、画面演示类视频。";
        }
        if (self.provider == DAIProviderGPT) {
            return @"GPT 优势：逻辑总结、爆款脚本拆解与 PPT/图表识图表现极稳，适合知识干货与创作学习类视频。";
        }
        return @"DeepSeek 优势：中文深度思辨与高密度总结性价比极高；deepseek-flash 原生支持识图，deepseek-v4-pro 最适合纯文案深度精修或接力第 2 步。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 2;
    if (section == 2) return self.presets.count;
    return self.fetchedModels.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *currentModel = [[DAIConfig shared] modelForProvider:self.provider];

    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.numberOfLines = 0;
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.lineSpacing = 4.0;
        cell.textLabel.attributedText = [[NSAttributedString alloc] initWithString:DAIKeyGuideTextForProvider(self.provider) attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13.0],
            NSForegroundColorAttributeName: [UIColor secondaryLabelColor],
            NSParagraphStyleAttributeName: ps
        }];
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        if (indexPath.row == 0) {
            cell.textLabel.text = self.isFetching ? @"正在从接口拉取可用模型…" : @"从接口拉取最新可用模型 (/models)";
            cell.textLabel.textColor = DAIAccentTeal();
            cell.imageView.image = DAISymbolImage(@"arrow.clockwise.circle", DAIAccentTeal());
        } else {
            cell.textLabel.text = @"手动输入自定义模型 ID…";
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.imageView.image = DAISymbolImage(@"pencil.circle", [UIColor systemBlueColor]);
        }
        return cell;
    }

    if (indexPath.section == 2) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        DAIModelOption *opt = self.presets[indexPath.row];
        cell.textLabel.text = [NSString stringWithFormat:@"%@（%@）", opt.modelId, opt.subtitle];
        cell.textLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        cell.textLabel.numberOfLines = 0;
        NSString *cap = opt.supportsVideo ? @"支持视频流+截图" : (opt.supportsVision ? @"支持识图+文案" : @"纯文本推理");
        cell.detailTextLabel.text = [NSString stringWithFormat:@"[%@] · %@", opt.tierLabel, cap];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = [opt.modelId isEqualToString:currentModel] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        cell.tintColor = DAIAccentTeal();
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSString *mid = self.fetchedModels[indexPath.row];
    cell.textLabel.text = mid;
    cell.textLabel.font = [UIFont systemFontOfSize:14.5];
    cell.accessoryType = [mid isEqualToString:currentModel] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = DAIAccentTeal();
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) return;

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            if (self.isFetching) return;
            self.isFetching = YES;
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
            __weak typeof(self) weakSelf = self;
            [DAIApiClient fetchModelsForProvider:self.provider completion:^(BOOL success, NSArray<NSString *> *models, NSString * _Nullable err) {
                if (!weakSelf) return;
                weakSelf.isFetching = NO;
                if (success) {
                    weakSelf.fetchedModels = models;
                    [weakSelf.tableView reloadData];
                } else {
                    [weakSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
                    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"拉取模型失败" message:err ?: @"请检查 Key 和 Base URL" preferredStyle:UIAlertControllerStyleAlert];
                    [al addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
                    [weakSelf presentViewController:al animated:YES completion:nil];
                }
            }];
        } else {
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"自定义模型 ID" message:@"请输入接口支持的精确模型名称" preferredStyle:UIAlertControllerStyleAlert];
            [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.text = [[DAIConfig shared] modelForProvider:self.provider];
                tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            }];
            [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                NSString *v = al.textFields.firstObject.text ?: @"";
                if (v.length > 0) {
                    [[DAIConfig shared] setModel:v forProvider:self.provider];
                    if (self.onSelected) self.onSelected();
                    [self.navigationController popViewControllerAnimated:YES];
                }
            }]];
            [self presentViewController:al animated:YES completion:nil];
        }
        return;
    }

    NSString *picked = (indexPath.section == 2) ? self.presets[indexPath.row].modelId : self.fetchedModels[indexPath.row];
    [[DAIConfig shared] setModel:picked forProvider:self.provider];
    if (self.onSelected) self.onSelected();
    [self.navigationController popViewControllerAnimated:YES];
}

@end

#pragma mark - 2. Provider Config Sub-Page

@interface DAIProviderConfigViewController : DAIAmberBaseTableViewController
@property (nonatomic, assign) DAIProvider provider;
@property (nonatomic, assign) BOOL isTesting;
@end

@implementation DAIProviderConfigViewController

- (instancetype)initWithProvider:(DAIProvider)provider {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _provider = provider;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [DAIConfig displayNameForProvider:self.provider];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSString *)maskedKey:(NSString *)key {
    if (key.length == 0) return @"未填写";
    if (key.length <= 8) return @"••••••••";
    return [NSString stringWithFormat:@"%@••••%@", [key substringToIndex:4], [key substringFromIndex:key.length - 4]];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 4; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"配置说明（新手必看）";
    if (section == 1) return @"密钥与模型选择";
    if (section == 2) return @"高级能力开关";
    return @"连通性验证";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) return @"Base URL 支持下拉选官方/中转或手动输入，插件会自动补齐接口路径。";
    if (section == 2 && self.provider == DAIProviderDeepSeek) {
        return @"提示：deepseek-flash 原生支持识图；deepseek-v4-pro 为纯文本深度推理模型，会自动跳过传图避免 400 报错。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 3;
    if (section == 2) {
        if (self.provider == DAIProviderGemini) return 3;
        if (self.provider == DAIProviderGPT) return 1;
        return 2;
    }
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.numberOfLines = 0;
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.lineSpacing = 4.0;
        cell.textLabel.attributedText = [[NSAttributedString alloc] initWithString:DAIKeyGuideTextForProvider(self.provider) attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13.0],
            NSForegroundColorAttributeName: [UIColor secondaryLabelColor],
            NSParagraphStyleAttributeName: ps
        }];
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"API Key";
            cell.detailTextLabel.text = [self maskedKey:[cfg apiKeyForProvider:self.provider]];
            cell.imageView.image = DAISymbolImage(@"key.fill", [UIColor systemOrangeColor]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"接口地址 (Base URL)";
            cell.detailTextLabel.text = [cfg baseURLForProvider:self.provider];
            cell.imageView.image = DAISymbolImage(@"network", [UIColor systemBlueColor]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"当前模型";
            cell.detailTextLabel.text = [cfg modelForProvider:self.provider];
            cell.imageView.image = DAISymbolImage(@"cpu", DAIAccentTeal());
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        return cell;
    }

    if (indexPath.section == 2) {
        if (self.provider == DAIProviderGemini) {
            if (indexPath.row == 0) {
                cell.textLabel.text = @"OpenAI 兼容格式（中转站）";
                UISwitch *sw = [[UISwitch alloc] init];
                sw.onTintColor = DAIAccentTeal();
                sw.on = cfg.geminiUseOpenAICompat;
                [sw addTarget:self action:@selector(toggleGeminiCompat:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            } else if (indexPath.row == 1) {
                cell.textLabel.text = @"直传视频流给 Gemini";
                UISwitch *sw = [[UISwitch alloc] init];
                sw.onTintColor = DAIAccentTeal();
                sw.on = cfg.sendVideoToGemini;
                [sw addTarget:self action:@selector(toggleGeminiVideo:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            } else {
                cell.textLabel.text = @"直传视频体积上限";
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld MB", (long)cfg.maxVideoMB];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
        } else if (self.provider == DAIProviderGPT) {
            cell.textLabel.text = @"附带当前视频画面截图";
            UISwitch *sw = [[UISwitch alloc] init];
            sw.onTintColor = DAIAccentTeal();
            sw.on = cfg.sendScreenshotToGPT;
            [sw addTarget:self action:@selector(toggleGPTShot:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            if (indexPath.row == 0) {
                cell.textLabel.text = @"附带画面截图 (仅 Flash)";
                UISwitch *sw = [[UISwitch alloc] init];
                sw.onTintColor = DAIAccentTeal();
                sw.on = cfg.deepseekSendScreenshot;
                [sw addTarget:self action:@selector(toggleDeepSeekShot:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            } else {
                cell.textLabel.text = @"开启深度思考模式 (thinking)";
                UISwitch *sw = [[UISwitch alloc] init];
                sw.onTintColor = DAIAccentTeal();
                sw.on = cfg.deepseekThinkingEnabled;
                [sw addTarget:self action:@selector(toggleDeepSeekThink:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
        }
        return cell;
    }

    cell.textLabel.text = self.isTesting ? @"正在测试接口连通性（最多 15 秒）…" : @"测试连接";
    cell.textLabel.textColor = DAIAccentTeal();
    cell.imageView.image = DAISymbolImage(@"bolt.horizontal.circle.fill", DAIAccentTeal());
    if (self.isTesting) {
        UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [sp startAnimating];
        cell.accessoryView = sp;
    } else {
        cell.accessoryView = nil;
    }
    return cell;
}

- (void)toggleGeminiCompat:(UISwitch *)sw { [DAIConfig shared].geminiUseOpenAICompat = sw.on; }
- (void)toggleGeminiVideo:(UISwitch *)sw  { [DAIConfig shared].sendVideoToGemini = sw.on; }
- (void)toggleGPTShot:(UISwitch *)sw      { [DAIConfig shared].sendScreenshotToGPT = sw.on; }
- (void)toggleDeepSeekShot:(UISwitch *)sw { [DAIConfig shared].deepseekSendScreenshot = sw.on; }
- (void)toggleDeepSeekThink:(UISwitch *)sw{ [DAIConfig shared].deepseekThinkingEnabled = sw.on; }

- (void)showURLPicker {
    DAIConfig *cfg = [DAIConfig shared];
    NSArray<DAIURLPreset *> *presets = [DAIConfig urlPresetsForProvider:self.provider];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择接口地址 (Base URL)" message:@"也可选择底部手动输入第三方中转站地址" preferredStyle:UIAlertControllerStyleActionSheet];
    for (DAIURLPreset *p in presets) {
        NSString *title = [NSString stringWithFormat:@"%@\n%@", p.title, p.urlString];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [cfg setBaseURL:p.urlString forProvider:self.provider];
            if (self.provider == DAIProviderGemini) cfg.geminiUseOpenAICompat = p.isOpenAICompat;
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"手动输入自定义中转 URL…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"自定义 Base URL" message:@"例如 https://your-proxy.com/v1" preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = [cfg baseURLForProvider:self.provider];
            tf.keyboardType = UIKeyboardTypeURL;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *b) {
            [cfg setBaseURL:al.textFields.firstObject.text ?: @"" forProvider:self.provider];
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UIAlertController *al = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"%@ API Key", [DAIConfig shortNameForProvider:self.provider]] message:@"仅保存在本地设备，不会上传至任何第三方服务器" preferredStyle:UIAlertControllerStyleAlert];
            [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.text = [cfg apiKeyForProvider:self.provider];
                tf.secureTextEntry = YES;
                tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            }];
            [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                [cfg setApiKey:al.textFields.firstObject.text ?: @"" forProvider:self.provider];
                [self.tableView reloadData];
            }]];
            [self presentViewController:al animated:YES completion:nil];
        } else if (indexPath.row == 1) {
            [self showURLPicker];
        } else {
            DAIModelPickerViewController *picker = [[DAIModelPickerViewController alloc] initWithProvider:self.provider];
            __weak typeof(self) weakSelf = self;
            picker.onSelected = ^{ [weakSelf.tableView reloadData]; };
            [self.navigationController pushViewController:picker animated:YES];
        }
        return;
    }

    if (indexPath.section == 2 && self.provider == DAIProviderGemini && indexPath.row == 2) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"直传视频体积上限 (1-50 MB)" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = [NSString stringWithFormat:@"%ld", (long)cfg.maxVideoMB];
            tf.keyboardType = UIKeyboardTypeNumberPad;
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            cfg.maxVideoMB = al.textFields.firstObject.text.integerValue;
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 3 && !self.isTesting) {
        self.isTesting = YES;
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:3] withRowAnimation:UITableViewRowAnimationNone];
        __weak typeof(self) weakSelf = self;
        [DAIApiClient testConnectionForProvider:self.provider completion:^(BOOL success, NSString *detail) {
            if (!weakSelf) return;
            weakSelf.isTesting = NO;
            [weakSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:3] withRowAnimation:UITableViewRowAnimationNone];
            UIAlertController *al = [UIAlertController alertControllerWithTitle:(success ? @"✅ 连接测试成功" : @"❌ 连接测试失败") message:detail preferredStyle:UIAlertControllerStyleAlert];
            if (!success) {
                [al addAction:[UIAlertAction actionWithTitle:@"复制错误详情" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    [UIPasteboard generalPasteboard].string = detail ?: @"";
                }]];
            }
            [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
            [weakSelf presentViewController:al animated:YES completion:nil];
        }];
    }
}

@end

#pragma mark - 3. Multi-Line Prompt Editor

@interface DAIPromptEditorViewController : UIViewController
@property (nonatomic, strong) UITextView *editorView;
@end

@implementation DAIPromptEditorViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"编辑自定义提示词";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存" style:UIBarButtonItemStyleDone target:self action:@selector(saveTapped)];

    self.editorView = [[UITextView alloc] init];
    self.editorView.translatesAutoresizingMaskIntoConstraints = NO;
    self.editorView.font = [UIFont systemFontOfSize:15];
    self.editorView.layer.cornerRadius = 14.0;
    self.editorView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.editorView.textContainerInset = UIEdgeInsetsMake(14, 12, 14, 12);
    self.editorView.text = [DAIConfig shared].customPrompt;
    [self.view addSubview:self.editorView];

    UIButton *resetBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    resetBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [resetBtn setTitle:@"恢复默认学习笔记提示词" forState:UIControlStateNormal];
    [resetBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    resetBtn.titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    [resetBtn addTarget:self action:@selector(resetTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:resetBtn];

    [NSLayoutConstraint activateConstraints:@[
        [self.editorView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16],
        [self.editorView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [self.editorView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [self.editorView.heightAnchor constraintEqualToConstant:280],
        [resetBtn.topAnchor constraintEqualToAnchor:self.editorView.bottomAnchor constant:14],
        [resetBtn.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor]
    ]];
}

- (void)saveTapped {
    DAIConfig *cfg = [DAIConfig shared];
    cfg.customPrompt = self.editorView.text ?: @"";
    cfg.selectedTemplateId = @"custom";
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)resetTapped { self.editorView.text = [DAIConfig defaultPrompt]; }

@end

#pragma mark - 4. History Notes Viewer

@interface DAIHistoryViewController : DAIAmberBaseTableViewController
@property (nonatomic, strong) NSMutableArray<DAIHistoryItem *> *items;
@end

@implementation DAIHistoryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"历史学习笔记";
    self.items = [[[DAIConfig shared] historyItems] mutableCopy];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空" style:UIBarButtonItemStylePlain target:self action:@selector(clearAllTapped)];
}

- (void)clearAllTapped {
    if (self.items.count == 0) return;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"清空全部历史笔记？" message:@"清空后无法恢复" preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [[DAIConfig shared] clearAllHistory];
        [self.items removeAllObjects];
        [self.tableView reloadData];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return MAX(1, self.items.count); }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.items.count == 0) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        empty.textLabel.text = @"暂无历史笔记，轻点悬浮球分析视频后会自动保存";
        empty.textLabel.textColor = [UIColor secondaryLabelColor];
        empty.textLabel.font = [UIFont systemFontOfSize:14];
        empty.textLabel.numberOfLines = 0;
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    DAIHistoryItem *item = self.items[indexPath.row];
    cell.textLabel.text = item.videoTitle;
    cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    NSString *author = item.authorName.length > 0 ? [NSString stringWithFormat:@"@%@ · ", item.authorName] : @"";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@ · %@", author, item.createdAt, item.providerSummary];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return self.items.count > 0; }

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.row < (NSInteger)self.items.count) {
        [[DAIConfig shared] deleteHistoryItemAtIndex:indexPath.row];
        [self.items removeObjectAtIndex:indexPath.row];
        [self.tableView reloadData];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.items.count == 0) return;
    DAIHistoryItem *item = self.items[indexPath.row];
    [self dismissViewControllerAnimated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIWindow *win = [DAIVideoExtractor activeKeyWindow];
            if (!win) return;
            DAIFloatingCard *card = [DAIFloatingCard showInWindow:win];
            [card showPlainText:item.contentText title:item.videoTitle];
        });
    }];
}

@end

#pragma mark - 5. Dedicated AI Assistant Hub Sub-Page (ALL AI Configs Grouped Together!)

@interface DAIAIHubSettingsViewController : DAIAmberBaseTableViewController
@end

@implementation DAIAIHubSettingsViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"AI 助手"; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 5; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"悬浮球开关";
        case 1: return @"模型协同模式";
        case 2: return @"AI 模型与接口配置（点进含 Key 配置必读）";
        case 3: return @"提示词模板与历史笔记";
        case 4: return @"悬浮球与悬浮卡片外观";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"开启后抖音界面显示发光 AI 悬浮球：轻点弹出分析/一键识曲菜单，长按直达设置。";
    if (section == 2) return @"国内免 VPN 推荐 DeepSeek 官方 Key（deepseek-flash 支持识图）；Gemini / GPT 官方接口需非港澳节点 VPN，或改用中转站 URL。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    DAIConfig *cfg = [DAIConfig shared];
    switch (section) {
        case 0: return 1;
        case 1:
            if (cfg.runMode == DAIRunModeSingle) return 2;
            if (cfg.runMode == DAIRunModeParallel) return 4;
            return 3;
        case 2: return 3;
        case 3: return 3;
        case 4: return 4;
        default: return 0;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = @"启用 AI 悬浮球";
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        cell.detailTextLabel.text = cfg.pluginEnabled ? @"已开启 · 悬浮球支持 AI 分析与一键识曲" : @"未开启 · 打开后在屏幕边缘显示悬浮球";
        cell.detailTextLabel.textColor = cfg.pluginEnabled ? DAIAccentTeal() : [UIColor secondaryLabelColor];
        cell.imageView.image = DAISymbolImage(@"sparkles", DAIAccentTeal());
        UISwitch *sw = [[UISwitch alloc] init];
        sw.onTintColor = DAIAccentTeal();
        sw.on = cfg.pluginEnabled;
        [sw addTarget:self action:@selector(togglePluginEnabled:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        if (indexPath.row == 0) {
            cell.textLabel.text = @"协同方式";
            cell.detailTextLabel.text = [DAIConfig displayNameForMode:cfg.runMode];
            cell.imageView.image = DAISymbolImage(@"square.stack.3d.up.fill", [UIColor systemBlueColor]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (cfg.runMode == DAIRunModeSingle) {
            cell.textLabel.text = @"当前主力模型";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ (%@)", [DAIConfig shortNameForProvider:cfg.singleProvider], [cfg modelForProvider:cfg.singleProvider]];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (cfg.runMode == DAIRunModeParallel) {
            DAIProvider p = (DAIProvider)(indexPath.row - 1);
            cell.textLabel.text = [NSString stringWithFormat:@"参与并行：%@", [DAIConfig displayNameForProvider:p]];
            UISwitch *sw = [[UISwitch alloc] init];
            sw.onTintColor = DAIAccentTeal();
            sw.tag = p;
            sw.on = (p == DAIProviderGemini) ? cfg.parallelEnableGemini : (p == DAIProviderGPT ? cfg.parallelEnableGPT : cfg.parallelEnableDeepSeek);
            [sw addTarget:self action:@selector(toggleParallelProvider:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        if (indexPath.row == 1) {
            cell.textLabel.text = @"第 1 步 · 识别视频/画面";
            cell.detailTextLabel.text = [DAIConfig shortNameForProvider:cfg.relayExtractorProvider];
        } else {
            cell.textLabel.text = @"第 2 步 · 深度整理笔记";
            cell.detailTextLabel.text = [DAIConfig shortNameForProvider:cfg.relayWriterProvider];
        }
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (indexPath.section == 2) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        DAIProvider p = (DAIProvider)indexPath.row;
        BOOL hasKey = ([cfg apiKeyForProvider:p].length > 0);
        cell.textLabel.text = [DAIConfig displayNameForProvider:p];
        cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        NSString *vpnTag = (p == DAIProviderDeepSeek) ? @"免VPN直连" : @"官方需非港澳VPN/或中转";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ · %@", [cfg modelForProvider:p], hasKey ? @"已配Key" : @"未填Key", vpnTag];
        cell.detailTextLabel.textColor = hasKey ? DAIAccentTeal() : [UIColor secondaryLabelColor];
        NSString *sym = (p == DAIProviderGemini) ? @"wand.and.stars" : (p == DAIProviderGPT ? @"brain.head.profile" : @"flame.fill");
        UIColor *col  = (p == DAIProviderGemini) ? [UIColor systemBlueColor] : (p == DAIProviderGPT ? DAIAccentTeal() : [UIColor systemIndigoColor]);
        cell.imageView.image = DAISymbolImage(sym, col);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (indexPath.section == 3) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"分析模板";
            cell.detailTextLabel.text = [cfg activeTemplateTitle];
            cell.imageView.image = DAISymbolImage(@"text.badge.star", [UIColor systemPurpleColor]);
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"编辑自定义提示词";
            cell.imageView.image = DAISymbolImage(@"square.and.pencil", [UIColor systemBlueColor]);
        } else {
            cell.textLabel.text = @"历史学习笔记";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu 条", (unsigned long)[cfg historyItems].count];
            cell.imageView.image = DAISymbolImage(@"clock.arrow.circlepath", DAIAccentTeal());
        }
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    if (indexPath.row == 0) {
        cell.textLabel.text = @"悬浮球尺寸";
        NSArray *names = @[@"小 (42pt)", @"中 (48pt)", @"大 (54pt)"];
        cell.detailTextLabel.text = names[MIN(2, MAX(0, (NSInteger)cfg.buttonSizeStyle))];
        cell.imageView.image = DAISymbolImage(@"circle.dashed", [UIColor systemTealColor]);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.row == 1) {
        cell.textLabel.text = @"闲置自动贴边半透明";
        cell.imageView.image = DAISymbolImage(@"eye.slash", [UIColor systemGrayColor]);
        UISwitch *sw = [[UISwitch alloc] init];
        sw.onTintColor = DAIAccentTeal();
        sw.on = cfg.buttonAutoDockFade;
        [sw addTarget:self action:@selector(toggleAutoDock:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.row == 2) {
        cell.textLabel.text = @"点击悬浮球弹出确认/菜单框";
        cell.imageView.image = DAISymbolImage(@"checkmark.shield", DAIAccentTeal());
        UISwitch *sw = [[UISwitch alloc] init];
        sw.onTintColor = DAIAccentTeal();
        sw.on = cfg.confirmBeforeAnalyze;
        [sw addTarget:self action:@selector(toggleConfirmAnalyze:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.textLabel.text = @"重置悬浮卡片尺寸";
        cell.detailTextLabel.text = (cfg.savedCardWidth > 0) ? [NSString stringWithFormat:@"%.0f×%.0f", cfg.savedCardWidth, cfg.savedCardHeight] : @"默认";
        cell.imageView.image = DAISymbolImage(@"arrow.up.left.and.arrow.down.right", [UIColor systemBlueColor]);
    }
    return cell;
}

- (void)togglePluginEnabled:(UISwitch *)sw {
    [DAIConfig shared].pluginEnabled = sw.on;
    [DAIFloatingButton syncVisibilityWithConfig];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)toggleParallelProvider:(UISwitch *)sw {
    DAIConfig *cfg = [DAIConfig shared];
    if (sw.tag == DAIProviderGemini)   cfg.parallelEnableGemini = sw.on;
    if (sw.tag == DAIProviderGPT)      cfg.parallelEnableGPT = sw.on;
    if (sw.tag == DAIProviderDeepSeek) cfg.parallelEnableDeepSeek = sw.on;
}
- (void)toggleAutoDock:(UISwitch *)sw {
    [DAIConfig shared].buttonAutoDockFade = sw.on;
    [DAIFloatingButton applyAppearanceFromConfig];
}
- (void)toggleConfirmAnalyze:(UISwitch *)sw {
    [DAIConfig shared].confirmBeforeAnalyze = sw.on;
}

- (void)pickProviderWithTitle:(NSString *)title onPick:(void (^)(DAIProvider p))onPick {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSInteger i = 0; i <= 2; i++) {
        DAIProvider p = (DAIProvider)i;
        [sheet addAction:[UIAlertAction actionWithTitle:[DAIConfig displayNameForProvider:p] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            onPick(p);
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择模型协同方式" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
            for (NSInteger m = 0; m <= 2; m++) {
                [sheet addAction:[UIAlertAction actionWithTitle:[DAIConfig displayNameForMode:(DAIRunMode)m] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    cfg.runMode = (DAIRunMode)m;
                    [self.tableView reloadData];
                }]];
            }
            [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:sheet animated:YES completion:nil];
        } else if (cfg.runMode == DAIRunModeSingle) {
            [self pickProviderWithTitle:@"选择单模型主力厂商" onPick:^(DAIProvider p) { cfg.singleProvider = p; }];
        } else if (cfg.runMode == DAIRunModeRelay) {
            if (indexPath.row == 1) {
                [self pickProviderWithTitle:@"第 1 步：选择看视频/识图模型" onPick:^(DAIProvider p) { cfg.relayExtractorProvider = p; }];
            } else {
                [self pickProviderWithTitle:@"第 2 步：选择深度笔记整理模型" onPick:^(DAIProvider p) { cfg.relayWriterProvider = p; }];
            }
        }
        return;
    }

    if (indexPath.section == 2) {
        [self.navigationController pushViewController:[[DAIProviderConfigViewController alloc] initWithProvider:(DAIProvider)indexPath.row] animated:YES];
        return;
    }

    if (indexPath.section == 3) {
        if (indexPath.row == 0) {
            UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择预设分析模板" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
            for (DAIPromptTemplate *tpl in [DAIConfig promptTemplates]) {
                [sheet addAction:[UIAlertAction actionWithTitle:tpl.title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    cfg.selectedTemplateId = tpl.templateId;
                    [self.tableView reloadData];
                }]];
            }
            [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:sheet animated:YES completion:nil];
        } else if (indexPath.row == 1) {
            [self.navigationController pushViewController:[[DAIPromptEditorViewController alloc] init] animated:YES];
        } else {
            [self.navigationController pushViewController:[[DAIHistoryViewController alloc] initWithStyle:UITableViewStyleInsetGrouped] animated:YES];
        }
        return;
    }

    if (indexPath.section == 4) {
        if (indexPath.row == 0) {
            UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择悬浮球尺寸" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
            NSArray *names = @[@"小 (42pt)", @"中 (48pt)", @"大 (54pt)"];
            for (NSInteger i = 0; i < 3; i++) {
                [sheet addAction:[UIAlertAction actionWithTitle:names[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    cfg.buttonSizeStyle = (DAIButtonSizeStyle)i;
                    [DAIFloatingButton applyAppearanceFromConfig];
                    [self.tableView reloadData];
                }]];
            }
            [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:sheet animated:YES completion:nil];
        } else if (indexPath.row == 3) {
            cfg.savedCardWidth = 0;
            cfg.savedCardHeight = 0;
            [self.tableView reloadData];
        }
    }
}

@end

#pragma mark - 6. Cleaner / Music / Joker Sub-Pages

@interface DAICleanerConfigViewController : DAIAmberBaseTableViewController
@end

@implementation DAICleanerConfigViewController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"关注清理"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"扫描筛选规则" : @"执行扫描与清理";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"自动识别已注销/封禁/系统重置号，以及超过设定天数未更新的停更号；批量取关内置 1.5~3 秒随机安全间隔防频控。";
    return nil;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 2 : 1; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.textLabel.text = @"自动排除互关好友与密友";
            c.detailTextLabel.text = @"开启后保护互关朋友与密友不被误扫";
            c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            UISwitch *sw = [[UISwitch alloc] init];
            sw.onTintColor = DAIAccentTeal();
            sw.on = cfg.cleanerExcludeMutualAndClose;
            [sw addTarget:self action:@selector(toggleExclude:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw;
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            return c;
        }
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        c.textLabel.text = @"长期停更天数阈值";
        c.detailTextLabel.text = [NSString stringWithFormat:@"%ld 天", (long)cfg.cleanerInactiveDays];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"进入扫描页（分页扫描 + 批量取关）";
    c.textLabel.textColor = DAIAccentTeal();
    c.imageView.image = DAISymbolImage(@"person.crop.circle.badge.minus", DAIAccentTeal());
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)toggleExclude:(UISwitch *)sw { [DAIConfig shared].cleanerExcludeMutualAndClose = sw.on; }
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 1) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择长期停更天数阈值" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *d in @[@90, @180, @365]) {
            [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%ld 天", (long)d.integerValue] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                [DAIConfig shared].cleanerInactiveDays = d.integerValue;
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
    } else if (indexPath.section == 1) {
        [DAIFollowCleanerViewController presentFromViewController:self];
    }
}
@end

@interface DAIMusicConfigViewController : DAIAmberBaseTableViewController
@end

@implementation DAIMusicConfigViewController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"一键识曲"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"识曲引擎配置" : @"快捷触发";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"视频播放页轻点 AI 悬浮球即可直接选「🎵 一键识曲」。iOS 15.0+ 默认调用系统原生 ShazamKit 指纹识别（免费免 Key）；如需兜底可选填 AudD Token。";
    return nil;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 2 : 1; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        if (indexPath.row == 0) {
            c.textLabel.text = @"主识曲引擎";
            c.detailTextLabel.text = @"ShazamKit (iOS 15+ 原生)";
            c.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            NSString *tk = [DAIConfig shared].musicAuddToken;
            c.textLabel.text = @"AudD 兜底 Token（可选）";
            c.detailTextLabel.text = tk.length > 0 ? @"已配置" : @"未填写";
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"立即识别当前视频背景音乐";
    c.textLabel.textColor = DAIAccentTeal();
    c.imageView.image = DAISymbolImage(@"music.note", DAIAccentTeal());
    return c;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 1) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"AudD 第三方识曲 Token（可选）" message:@"仅在 ShazamKit 未命中时作为兜底，留空即可" preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = [DAIConfig shared].musicAuddToken;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [DAIConfig shared].musicAuddToken = al.textFields.firstObject.text ?: @"";
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
    } else if (indexPath.section == 1) {
        [self dismissViewControllerAnimated:YES completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [DAIMusicRecognizer recognizeCurrentVideoMusic];
            });
        }];
    }
}
@end

@interface DAIJokerSettingsViewController : DAIAmberBaseTableViewController
@end

@implementation DAIJokerSettingsViewController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"伪装主页"; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"开关与恢复策略" : @"触发伪装与一键还原";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"纯本机 UI 娱乐渲染模拟，绝不修改服务器真实资料，不影响真实点赞、关注、评论与私信。重启抖音默认持续保持伪装，仅在「我」主页主动下拉刷新或点击下方「立即退出伪装」时恢复原主页。";
    return nil;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 3 : 2; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [[UISwitch alloc] init];
        sw.onTintColor = DAIAccentTeal();
        if (indexPath.row == 0) {
            c.textLabel.text = @"启用「伪装主页」与他人主页快捷按钮";
            c.detailTextLabel.text = cfg.hasAcceptedJokerDisclaimer
                ? @"已通过免责确认 · 浏览他人主页封面右上角出现「✦ 伪装」按钮"
                : @"首次开启需先阅读 10 秒并手动输入免责确认语句（不影响其他功能）";
            sw.on = cfg.jokerEnabled && cfg.hasAcceptedJokerDisclaimer;
            [sw addTarget:self action:@selector(toggleJoker:) forControlEvents:UIControlEventValueChanged];
        } else if (indexPath.row == 1) {
            c.textLabel.text = @"「我」主页下拉刷新恢复原主页";
            c.detailTextLabel.text = @"默认开启（仅在主页顶部用力下拉刷新恢复，正常下滑刷作品不触发）";
            sw.on = cfg.jokerPullRefreshRestore;
            [sw addTarget:self action:@selector(togglePullRestore:) forControlEvents:UIControlEventValueChanged];
        } else {
            c.textLabel.text = @"重启抖音后自动恢复原主页";
            c.detailTextLabel.text = @"默认关闭（重启抖音仍持续保持伪装，直到手动恢复）";
            sw.on = cfg.jokerAutoRestoreOnRestart;
            [sw addTarget:self action:@selector(toggleAutoRestore:) forControlEvents:UIControlEventValueChanged];
        }
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.accessoryView = sw;
        return c;
    }
    if (indexPath.row == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.textLabel.text = @"输入目标抖音号 / 个人主页分享链接";
        c.textLabel.textColor = DAIAccentTeal();
        NSString *cur = [DAIJokerProfile activeTargetSummary];
        c.detailTextLabel.text = cur ? [NSString stringWithFormat:@"当前模拟中：%@", cur] : @"核对头像昵称后将本机「我」主页模拟为目标主页";
        c.detailTextLabel.textColor = cur ? DAIAccentTeal() : [UIColor secondaryLabelColor];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"立即退出伪装 · 恢复本人原主页";
    c.textLabel.textColor = [UIColor systemRedColor];
    return c;
}
- (void)toggleJoker:(UISwitch *)sw {
    if (sw.on && ![DAIConfig shared].hasAcceptedJokerDisclaimer) {
        [sw setOn:NO animated:YES];
        __weak typeof(self) weakSelf = self;
        [DAIJokerProfile presentDisclaimerGateFromViewController:self onAccepted:^{
            [DAIConfig shared].jokerEnabled = YES;
            [DAIJokerProfile syncWithConfig];
            [weakSelf.tableView reloadData];
        }];
        return;
    }
    [DAIConfig shared].jokerEnabled = sw.on;
    [DAIJokerProfile syncWithConfig];
}
- (void)togglePullRestore:(UISwitch *)sw {
    [DAIConfig shared].jokerPullRefreshRestore = sw.on;
}
- (void)toggleAutoRestore:(UISwitch *)sw {
    [DAIConfig shared].jokerAutoRestoreOnRestart = sw.on;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;
    if (indexPath.row == 0) {
        __weak typeof(self) weakSelf = self;
        [DAIJokerProfile promptTargetInputFromViewController:self onActivated:^{
            [weakSelf.tableView reloadData];
        }];
    } else {
        [DAIJokerProfile restoreOriginalProfileWithToast:YES];
        [self.tableView reloadData];
    }
}
@end

#pragma mark - 6.5 Playback & Feed Enhancements (播放与刷视频增强 · v4.4 40.6.0 实证精准版)

@interface DAIPlaybackSettingsViewController : DAIAmberBaseTableViewController
@end

@implementation DAIPlaybackSettingsViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"播放增强";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"播放体验与手势控制";
    if (section == 1) return @"首页推荐流智能过滤（仅首页推荐）";
    return @"40.6.0 运行时自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"自动连播直连抖音原生连播引擎并带循环兜底；默认倍速作用于 AWEDPlayerSpeedController，不干扰长按倍速，自动跳过图文与直播间。";
    }
    if (section == 1) {
        return @"过滤仅作用于首页推荐流 AWEHotListDataController 且带防空屏保底，绝不碰私信与全局网络。";
    }
    return @"可随时查看每一条 40.6.0 Hook 的真实挂载状态与方法签名。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 6;
    if (section == 1) return 3;
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"自动连播下一条";
            c.detailTextLabel.text = @"播完自动切下一条（打开评论/分享面板时自动暂停）";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"play.circle.fill", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackAutoPlayNext target:self action:@selector(toggleAutoPlay:)];
            return c;
        }
        if (indexPath.row == 1) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"默认播放倍速";
            double r = cfg.playbackDefaultRate;
            c.detailTextLabel.text = (fabs(r - 1.0) < 0.05) ? @"1.0x（关闭）" : [NSString stringWithFormat:@"%.2gx", r];
            c.detailTextLabel.textColor = (fabs(r - 1.0) > 0.05) ? [DAITheme amberLightText] : [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"gauge.with.dots.needle.67percent", [DAITheme amberAccent]);
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        if (indexPath.row == 2) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"首页沉浸全屏（透明底栏）";
            c.detailTextLabel.text = @"透明化 AWENormalModeTabBar 背景与毛玻璃遮罩，实时开关";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"arrow.up.left.and.arrow.down.right", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackHomeFullscreen target:self action:@selector(toggleFullscreen:)];
            return c;
        }
        if (indexPath.row == 3) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"防双指误触缩放清屏";
            c.detailTextLabel.text = @"拦截刷视频时双指误触进入纯享清屏缩放模式";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"hand.raised.fill", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackPinchGuard target:self action:@selector(togglePinchGuard:)];
            return c;
        }
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"打开评论区暂停视频";
        c.detailTextLabel.text = @"点开评论自动暂停播放，关掉评论区自动恢复播放";
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.imageView.image = DAISymbolImage(@"pause.circle.fill", [DAITheme amberAccent]);
        if (indexPath.row == 4) {
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackPauseOnComment target:self action:@selector(togglePauseOnComment:)];
            return c;
        }
        c.textLabel.text = @"常显视频进度条与时间";
        c.detailTextLabel.text = @"在视频底部贴边常显进度条与 00:00 / 00:00 实时时间";
        c.imageView.image = DAISymbolImage(@"slider.horizontal.3", [DAITheme amberAccent]);
        c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackAlwaysShowProgress target:self action:@selector(toggleAlwaysProgress:)];
        return c;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"自动过滤广告 / 投流视频";
            c.detailTextLabel.text = @"刷新首页推荐流时跳过商业广告与 DOU+ 投流";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"shield.lefthalf.filled", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackFilterAds target:self action:@selector(toggleFilterAds:)];
            return c;
        }
        if (indexPath.row == 1) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"自动过滤直播间预览流";
            c.detailTextLabel.text = @"刷新首页推荐流时跳过穿插的直播间卡片";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"video.slash.fill", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackFilterLive target:self action:@selector(toggleFilterLive:)];
            return c;
        }
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        c.textLabel.text = @"过滤低赞视频";
        c.detailTextLabel.text = (cfg.playbackLowLikesMin > 0)
            ? [NSString stringWithFormat:@"跳过 < %ld 赞", (long)cfg.playbackLowLikesMin]
            : @"关闭";
        c.detailTextLabel.textColor = (cfg.playbackLowLikesMin > 0) ? [DAITheme amberLightText] : [DAITheme secondaryText];
        c.imageView.image = DAISymbolImage(@"heart.slash.fill", [DAITheme amberAccent]);
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"🔍 查看 40.6.0 挂载状态（自检）";
    c.textLabel.textColor = [DAITheme emeraldAccent];
    c.imageView.image = DAISymbolImage(@"checkmark.seal.fill", [DAITheme emeraldAccent]);
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)toggleAutoPlay:(UISwitch *)sw { [DAIConfig shared].playbackAutoPlayNext = sw.on; }
- (void)toggleFullscreen:(UISwitch *)sw { [DAIConfig shared].playbackHomeFullscreen = sw.on; [DAIPlaybackEnhance syncLiveUIWithConfig]; }
- (void)togglePinchGuard:(UISwitch *)sw { [DAIConfig shared].playbackPinchGuard = sw.on; }
- (void)togglePauseOnComment:(UISwitch *)sw { [DAIConfig shared].playbackPauseOnComment = sw.on; }
- (void)toggleAlwaysProgress:(UISwitch *)sw { [DAIConfig shared].playbackAlwaysShowProgress = sw.on; [DAIPlaybackEnhance syncLiveUIWithConfig]; }
- (void)toggleFilterAds:(UISwitch *)sw { [DAIConfig shared].playbackFilterAds = sw.on; }
- (void)toggleFilterLive:(UISwitch *)sw { [DAIConfig shared].playbackFilterLive = sw.on; }

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 1) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择默认播放倍速" message:@"新视频起播时自动生效，不影响手动长按倍速" preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *rates = @[@1.0, @1.25, @1.5, @2.0];
        for (NSNumber *rn in rates) {
            double r = rn.doubleValue;
            NSString *title = (fabs(r - 1.0) < 0.05) ? @"1.0x（关闭默认倍速）" : [NSString stringWithFormat:@"%.2gx 播放", r];
            [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                [DAIConfig shared].playbackDefaultRate = r;
                [DAIPlaybackEnhance syncLiveUIWithConfig];
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (indexPath.section == 1 && indexPath.row == 2) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"低赞视频过滤阈值" message:@"首页推荐流自动跳过低于此点赞数的视频" preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *mins = @[@0, @500, @1000, @5000, @10000];
        for (NSNumber *mn in mins) {
            NSInteger m = mn.integerValue;
            NSString *title = (m == 0) ? @"关闭低赞过滤" : [NSString stringWithFormat:@"跳过低于 %ld 赞的视频", (long)m];
            [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                [DAIConfig shared].playbackLowLikesMin = m;
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (indexPath.section == 2) {
        NSString *report = [DAIPlaybackEnhance hookDiagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"播放增强 40.6.0 挂载自检" message:report preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制报告" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = report;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - 6.6 Private Message Anti-Recall Guard (私信防撤回与档案馆 · v4.5 实证零误伤版)

@interface DAIRecallSettingsViewController : DAIAmberBaseTableViewController
@end

@implementation DAIRecallSettingsViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"消息防撤回"; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"防撤回开关与本地档案馆" : @"40.6.0 运行时自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"严格原样透传所有正常私信，绝不影响正常收发；仅在对方触发撤回（Recall Content Hided / setRecalled:YES）且本地已缓存原始消息时保留气泡显示、贴琥珀「已防撤回」标签并归档（最多 100 条）。";
    }
    return @"如遇到异常或想确认 40.6.0 挂载状态，点此一键查看每条私信 Hook 签名。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"开启私信防撤回留存";
            c.detailTextLabel.text = @"对方撤回私信时保留原气泡、贴「已防撤回」并自动存档";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"shield.checkered", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.recallGuardEnabled target:self action:@selector(toggleRecall:)];
            return c;
        }
        if (indexPath.row == 1) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"拦截撤回时顶部琥珀提示";
            c.detailTextLabel.text = @"对方撤回瞬间顶部弹出简短提示（显示撤回原文）";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"bell.badge.fill", [DAITheme amberLightText]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.recallShowToast target:self action:@selector(toggleRecallToast:)];
            return c;
        }
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        c.textLabel.text = @"查看私信撤回档案馆";
        c.detailTextLabel.text = [NSString stringWithFormat:@"%lu 条", (unsigned long)[DAIRecallGuard archivedRecallCount]];
        c.detailTextLabel.textColor = [DAITheme amberLightText];
        c.imageView.image = DAISymbolImage(@"tray.full.fill", [DAITheme emeraldAccent]);
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }

    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"🔍 查看 40.6.0 防撤回挂载状态（自检）";
    c.textLabel.textColor = [DAITheme emeraldAccent];
    c.imageView.image = DAISymbolImage(@"checkmark.seal.fill", [DAITheme emeraldAccent]);
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}

- (void)toggleRecall:(UISwitch *)sw {
    [DAIConfig shared].recallGuardEnabled = sw.on;
    if (sw.on) {
        [DAIRecallGuard installIfEnabled];
    }
}
- (void)toggleRecallToast:(UISwitch *)sw { [DAIConfig shared].recallShowToast = sw.on; }

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 2) {
        [DAIRecallGuard presentRecallArchiveFromViewController:self];
        return;
    }
    if (indexPath.section == 1) {
        NSString *report = [DAIRecallGuard hookDiagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"私信防撤回 40.6.0 挂载自检" message:report preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制报告" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = report;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

@end

#pragma mark - 7. Usage Guide (使用说明)

@interface DAIUsageGuideViewController : DAIAmberBaseTableViewController
@property (nonatomic, strong) NSArray<NSDictionary *> *guideSections;
@end

@implementation DAIUsageGuideViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"使用说明";
    self.guideSections = @[
        @{
            @"header": @"一、快捷入口（无需悬浮球也能用）",
            @"body": @"1. 【长按视频菜单 · 推荐】：刷视频时长按画面，顶部卡片一键呼出：\n"
                     @"   • 作品数据（播放/点赞/属地/主页链接/下载原画）\n"
                     @"   • 无水印保存（高清视频/图集/原声/头像）\n"
                     @"   • 一键识曲（免权限 Shazam 声纹识曲）\n"
                     @"   • AI 分析（生成视频学习笔记，关悬浮球也能用）\n"
                     @"   • 打开助手（直达设置面板）\n"
                     @"2. 【抖音设置】：我 → 右上角菜单 → 设置 → 虎渐渐抖音助手。\n"
                     @"3. 【快捷悬浮球】：打开主面板顶部「显示快捷悬浮球」后，轻点小熊悬浮球弹出功能中心，长按直达设置。"
        },
        @{
            @"header": @"二、作品数据 · 解析接口 · 无水印保存",
            @"body": @"• 作品数据：查看作者头像（支持保存）、昵称、抖音号、UID、secUID、作品 ID、完整文案、属地、发布时间、播放/点赞/评论/收藏/分享/下载量、作品链接与主页链接。\n"
                     @"• 解析接口：可在主面板「解析接口」或作品卡片底部填写外部解析 URL 与可选 API Key（自动附带 Bearer / X-API-Key 请求头，亦支持 {url}/{aweme_id}/{key} 占位符），用于查询非本人作品精确播放量。\n"
                     @"• 无水印保存：自动识别视频或图集，显示实时下载进度并直接存入系统相册。"
        },
        @{
            @"header": @"三、播放增强 · 防误触与直播人数 · 消息防撤回",
            @"body": @"• 播放增强：支持自动连播、默认倍速（1.25x~2.0x）、首页沉浸全屏（透明底栏）、防双指误触清屏、过滤广告/直播间/低赞视频（附挂载自检）。\n"
                     @"• 防误触与直播人数：支持关注二次确认、点赞二次确认（含双击点赞）、收藏二次确认，独立开关按需开启；「直播显示实时人数」可直接将直播间右上角原生人数改为精确实时在线人数。\n"
                     @"• 自动续火花：自动读取登录 ID 并扫描互关好友，手动勾选发送对象（含底部一键测试发送）；一天最多发一次，仅在用户设定的允许时段内自动发送；上号检测与发送结果通过防重叠顶部队列陆续提示。\n"
                     @"• 发布时间与属地：在播放页视频文案正下方、底部进度条正上方固定位置，自动上移作者名与文案，以无边框柔和浅灰白小字显示精确到秒的发布时间与 IP 属地/定位（内置全国省市区 adcode 表，零额外联网），轻点该行可一键复制。\n"
                     @"• 秒过小程序广告：关闭时零挂载；开启后自动触发激励达标并关闭小程序/短剧激励视频广告（支持稳健秒过与极速直过双模式，附 40.6.0 运行时自检）。\n"
                     @"• 启动自动更新检测：有新版本发布时冷启动自动弹出更新提示（可在「关于与声明」中开关或手动检查更新）。\n"
                     @"• 消息防撤回：关闭时零挂载；开启后透传全部正常私信，对方撤回时保留原内容、在气泡旁显示琥珀色「已防撤回」标签并归档最近 100 条记录。"
        },
        @{
            @"header": @"四、AI 助手（支持三模型与中转 Key）",
            @"body": @"1. 在「AI 助手」填写任一家 API Key，即可通过长按视频菜单或悬浮球一键总结视频笔记、口播脚本并支持多轮追问。\n"
                     @"2. DeepSeek 官方 Key 国内免 VPN 直连；Gemini / GPT 官方接口需非港澳 VPN，或填写第三方中转 URL + Key。"
        },
        @{
            @"header": @"五、关注清理 · 一键识曲 · 伪装主页 · 本地刷礼",
            @"body": @"• 关注清理：排除互关与密友，筛选注销/停更账号（90/180/365 天）并按随机安全间隔批量取关。\n"
                     @"• 一键识曲：自动读取抖音原声或本地提取声纹直连 Shazam，支持跳转网易云 / QQ / Apple Music。\n"
                     @"• 伪装主页：完成 10 秒阅读并手动输入免责确认语句后解锁。浏览他人主页点击封面右上角「✦ 伪装」，仅在本机「我」主页模拟对方资料与作品，不影响他人主页与真实账号；恢复原主页后总开关保持开启。\n"
                     @"• 本地刷礼：开启后在直播间原生礼物面板点任意礼物即可在本机播放官方全屏特效与连击条，支持自定义虚拟钻石余额、礼物栏财富等级独立开关（Lv.1~75）、在线观众榜榜一同步与稀有礼物捕获库，底层硬锁零扣真钻；需真实送礼时关闭总开关即可。"
        }
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.guideSections.count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return self.guideSections[section][@"header"]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.numberOfLines = 0;
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 5.0;
    cell.textLabel.attributedText = [[NSAttributedString alloc] initWithString:self.guideSections[indexPath.section][@"body"] attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:13.8],
        NSForegroundColorAttributeName: [DAITheme primaryText],
        NSParagraphStyleAttributeName: ps
    }];
    return cell;
}

@end

#pragma mark - 7.5 Version Changelog (历史更新说明)

@interface DAIChangelogViewController : DAIAmberBaseTableViewController
@property (nonatomic, strong) NSArray<NSDictionary *> *releases;
@end

@implementation DAIChangelogViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"更新日志";
    self.releases = @[
        @{
            @"version": @"v1.0.2 · 评论暂停 & 无水印修复 & 极速冷启动",
            @"body": @"• 【新增 · 打开评论区暂停视频】：位于「播放增强」内（独立可开关），点开视频评论区自动暂停当前播放，关掉评论区自动恢复播放（原本手动暂停的视频不误播）\n"
                     @"• 【修复 · 无水印保存失效】：修复 iOS 14+「仅添加照片」权限被误判拒绝问题；新增优先 H.264 兼容流与多 CDN 线路自动切换、HTTP 403 与 MP4 文件头校验、特殊编码自动 AVAssetExportSession 转封装、移除会误删写入中临时文件的定时器，并提供系统分享兜底\n"
                     @"• 【性能与修复】：彻底修复 RootHide 冷启动卡顿（主路径 <5ms，耗时扫描移至后台）；恢复顶栏移除 t=0s 极速挂载与 24 层深度扫描；官方反馈渠道更新为 TG 频道 https://t.me/HJJHleper"
        },
        @{
            @"version": @"v1.0.1 · 顶栏移除 & 自动清缓存 & iOS 14 兼容",
            @"body": @"• 【新增 · 顶栏移除】：支持 12 个频道独立开关与自定义关键词，自动识别定位城市名，永久保护「推荐」\n"
                     @"• 【新增 · 启动自动清理缓存】：冷启动触发 1 次，白名单保护登录态/草稿/私信记录\n"
                     @"• 【修复】：移除 AVFAudio 硬链接完整支持 iOS 14.0+；修复本地刷礼余额刷新与自动续火花假成功提示"
        },
        @{
            @"version": @"v1.0.0 · 首发完整版",
            @"body": @"• 全新温暖琥珀炭黑控制面板，基于 DYYY 开源项目拓展，纯 Objective-C Runtime 编写，零 CydiaSubstrate 依赖、0ms 异步冷启动，完整适配抖音 40.6.0\n"
                     @"• 【秒过小程序广告】：支持模式 1（稳健秒过）与模式 2（极速直过）跳过小程序/短剧激励视频，屏蔽「再看一个」，关闭时零挂载并内置 40.6.0 运行时自检\n"
                     @"• 【启动自动更新弹窗】：内置国内 CDN 直连 + GitHub 官方接口双通道版本检测，新版本上线自动推送更新弹窗（支持一键前往下载、跳过此版本及手动检查更新）\n"
                     @"• 【发布时间与属地】：原生挂载播放页底部固定槽位，自动上推作者名与文案，无边框柔和浅灰白小字显示精确到秒发布时间 + 省市区属地，轻点一键复制\n"
                     @"• 【自动续火花】：自动识别登录 ID，IM 关系链 + 互关好友表 + 双游标关注分页三阶段全量扫描（支持备注名、实时搜索、按抖音号/UID 添加、底部一键测试发送），自定义允许时段，严格仅冷启动检测一次\n"
                     @"• 【防误触与直播人数】：关注 / 点赞（含双击）/ 收藏独立二次确认 + 直播间右上角原生实时在线人数\n"
                     @"• 【伪装主页】：10 秒免责确认门禁解锁，他人主页封面点「✦ 伪装」仅在本机「我」主页模拟资料、完整作品与首屏播放量；重启持续保持伪装，主动下拉刷新或设置页点恢复还原\n"
                     @"• 【全套内置模块】：本地刷礼（零扣真钻）、小熊快捷悬浮球、长按视频快捷菜单、作品数据（支持 TikHub 单 Key 查精确播放量）、无水印保存、消息防撤回与档案馆、播放增强、AI 助手、关注清理、一键识曲"
        }
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.releases.count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return self.releases[section][@"version"]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.numberOfLines = 0;
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 5.0;
    cell.textLabel.attributedText = [[NSAttributedString alloc] initWithString:self.releases[indexPath.section][@"body"] attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:13.5],
        NSForegroundColorAttributeName: [DAITheme primaryText],
        NSParagraphStyleAttributeName: ps
    }];
    return cell;
}

@end

#pragma mark - 8. About Plugin (关于插件)

@interface DAIAboutViewController : DAIAmberBaseTableViewController
@property (nonatomic, assign) BOOL isCheckingUpdate;
@end

@implementation DAIAboutViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"关于与声明"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"版本信息";
    if (section == 1) return @"声明与文档";
    return @"偏好管理";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"本插件基于 DYYY 开源项目进行开发与拓展，完全免费开源；已在抖音 40.6.0 测试通过，其他版本可能存在兼容性差异。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 7;
    if (section == 1) return 3;
    return 1;
}

- (void)toggleAutoUpdate:(UISwitch *)sw {
    [DAIConfig shared].autoCheckUpdateEnabled = sw.on;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        if (indexPath.row == 6) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"启动自动检查更新";
            cell.detailTextLabel.text = @"有新版本发布时冷启动自动弹出更新提示";
            cell.detailTextLabel.textColor = [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"arrow.triangle.2.circlepath.circle.fill", [DAITheme emeraldAccent]);
            cell.accessoryView = [DAITheme amberSwitchOn:[DAIConfig shared].autoCheckUpdateEnabled target:self action:@selector(toggleAutoUpdate:)];
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        if (indexPath.row == 0) {
            cell.textLabel.text = @"插件名称";
            cell.detailTextLabel.text = [DAIConfig pluginDisplayName];
            cell.imageView.image = DAISymbolImage(@"sparkles", DAIAccentTeal());
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"当前版本";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"v%@", [DAIConfig pluginVersion]];
            cell.imageView.image = DAISymbolImage(@"tag.fill", DAIAccentTeal());
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"构建时间";
            cell.detailTextLabel.text = [[DAIConfig buildTimeString] stringByReplacingOccurrencesOfString:@"_" withString:@" "];
            cell.imageView.image = DAISymbolImage(@"hammer.fill", [UIColor systemOrangeColor]);
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 3) {
            cell.textLabel.text = @"蓝奏云发布页";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"提取码 %@", [DAIConfig downloadPasscode]];
            cell.detailTextLabel.textColor = [DAITheme amberLightText];
            cell.imageView.image = DAISymbolImage(@"icloud.and.arrow.down.fill", [UIColor systemBlueColor]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (indexPath.row == 4) {
            cell.textLabel.text = @"TG 频道与反馈";
            cell.detailTextLabel.text = @"t.me/HJJHleper";
            cell.detailTextLabel.textColor = [DAITheme amberLightText];
            cell.imageView.image = DAISymbolImage(@"paperplane.fill", [DAITheme amberAccent]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"立即检查更新";
            cell.detailTextLabel.text = self.isCheckingUpdate ? @"正在检测中…" : @"在线检测最新版本";
            cell.detailTextLabel.textColor = self.isCheckingUpdate ? [DAITheme amberLightText] : [DAITheme emeraldAccent];
            cell.imageView.image = DAISymbolImage(@"icloud.and.arrow.down.fill", [DAITheme emeraldAccent]);
            if (self.isCheckingUpdate) {
                UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
                sp.color = [DAITheme amberAccent];
                [sp startAnimating];
                cell.accessoryView = sp;
                cell.accessoryType = UITableViewCellAccessoryNone;
            } else {
                cell.accessoryView = nil;
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
        }
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"使用须知与免责声明";
            cell.detailTextLabel.text = @"查看完整免责声明、合规条款与开源说明";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.imageView.image = DAISymbolImage(@"doc.text.fill", DAIAccentTeal());
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"使用说明";
            cell.detailTextLabel.text = @"长按视频菜单、全部核心功能与常见问题教程";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.imageView.image = DAISymbolImage(@"book.fill", [UIColor systemIndigoColor]);
        } else {
            cell.textLabel.text = @"更新日志";
            cell.detailTextLabel.text = @"查看 v1.0.0 以来每次版本更新记录";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.imageView.image = DAISymbolImage(@"clock.arrow.circlepath", [DAITheme emeraldAccent]);
        }
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = @"恢复默认设置";
    cell.textLabel.textColor = [UIColor systemRedColor];
    cell.detailTextLabel.text = @"可选择保留已填 API Key 或全部重置";
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.imageView.image = DAISymbolImage(@"arrow.counterclockwise", [UIColor systemRedColor]);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 3) {
        NSString *repo = [DAIConfig repoURLString];
        NSString *pass = [DAIConfig downloadPasscode];
        NSString *desc = pass.length > 0 ? [NSString stringWithFormat:@"%@\n提取码：%@", repo, pass] : repo;
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"蓝奏云官方发布页" message:desc preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"打开蓝奏云（自动复制提取码）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            if (pass.length > 0) [UIPasteboard generalPasteboard].string = pass;
            NSURL *u = [NSURL URLWithString:repo];
            if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"复制链接与提取码" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = desc;
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 0 && indexPath.row == 4) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"TG 频道与功能反馈"
                                                                    message:@"欢迎加入官方 TG 频道获取更新与反馈建议：\nhttps://t.me/HJJHleper"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"打开 TG 频道" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSURL *u = [NSURL URLWithString:@"https://t.me/HJJHleper"];
            if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"复制频道链接" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = @"https://t.me/HJJHleper";
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 0 && indexPath.row == 5) {
        if (self.isCheckingUpdate) return;
        self.isCheckingUpdate = YES;
        [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        __weak typeof(self) weakSelf = self;
        [DAIUpdateChecker checkManuallyFromViewController:self completion:^{
            if (!weakSelf) return;
            weakSelf.isCheckingUpdate = NO;
            [weakSelf.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:5 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
        }];
        return;
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UIWindow *win = self.view.window ?: [DAIVideoExtractor activeKeyWindow];
            if (win) [DAINoticeView showInWindow:win fromSettings:YES onDismiss:nil];
        } else if (indexPath.row == 1) {
            [self.navigationController pushViewController:[[DAIUsageGuideViewController alloc] init] animated:YES];
        } else {
            [self.navigationController pushViewController:[[DAIChangelogViewController alloc] init] animated:YES];
        }
        return;
    }

    if (indexPath.section == 2) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"恢复默认设置" message:@"请选择重置范围" preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"重置偏好（保留 API Key）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [[DAIConfig shared] resetPreferencesKeepingKeys:YES];
            [DAIFloatingButton applyAppearanceFromConfig];
            [DAIJokerProfile restoreOriginalProfileWithToast:NO];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"完全重置（含 API Key）" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [[DAIConfig shared] resetPreferencesKeepingKeys:NO];
            [DAIFloatingButton applyAppearanceFromConfig];
            [DAIJokerProfile restoreOriginalProfileWithToast:NO];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
    }
}

@end

@interface UIViewController (DAIQuickModuleModalDismiss)
- (void)dai_dismissQuickModal;
@end

#pragma mark - 9. Clean Root Settings Controller (虎渐渐抖音助手)

@implementation DAISettingsController

+ (void)presentFromTopViewController {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return;
    if ([top isKindOfClass:[DAISettingsController class]] ||
        ([top isKindOfClass:[UINavigationController class]] && [((UINavigationController *)top).viewControllers.firstObject isKindOfClass:[DAISettingsController class]])) {
        return;
    }
    DAISettingsController *vc = [[DAISettingsController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [top presentViewController:nav animated:YES completion:nil];
}

+ (void)presentHistoryFromTopViewController {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return;
    DAIHistoryViewController *vc = [[DAIHistoryViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭" style:UIBarButtonItemStyleDone target:vc action:@selector(dai_dismissModal)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [top presentViewController:nav animated:YES completion:nil];
}

+ (void)presentModuleWithKey:(NSString *)moduleKey {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return;
    UIViewController *vc = nil;
    if ([moduleKey isEqualToString:@"live"]) {
        vc = [DAILiveLocalGift createSettingsViewController];
    } else if ([moduleKey isEqualToString:@"joker"]) {
        vc = [[DAIJokerSettingsViewController alloc] init];
    } else if ([moduleKey isEqualToString:@"recall"]) {
        vc = [[DAIRecallSettingsViewController alloc] init];
    } else if ([moduleKey isEqualToString:@"playback"]) {
        vc = [[DAIPlaybackSettingsViewController alloc] init];
    } else if ([moduleKey isEqualToString:@"cleaner"]) {
        vc = [[DAICleanerConfigViewController alloc] init];
    } else if ([moduleKey isEqualToString:@"ai"]) {
        vc = [[DAIAIHubSettingsViewController alloc] init];
    } else if ([moduleKey isEqualToString:@"music"]) {
        vc = [[DAIMusicConfigViewController alloc] init];
    } else if ([moduleKey isEqualToString:@"confirm"]) {
        vc = [DAIConfirmGuard createSettingsViewController];
    } else if ([moduleKey isEqualToString:@"spark"]) {
        vc = [DAIAutoSpark createSettingsViewController];
    } else if ([moduleKey isEqualToString:@"meta"]) {
        vc = [DAIVideoMetaLabel createSettingsViewController];
    } else if ([moduleKey isEqualToString:@"miniad"]) {
        vc = [DAIMiniAppAdSkip createSettingsViewController];
    } else if ([moduleKey isEqualToString:@"topbar"]) {
        vc = [DAITopBarCleaner createSettingsViewController];
    } else if ([moduleKey isEqualToString:@"cache"]) {
        vc = [DAICacheCleaner createSettingsViewController];
    } else if ([moduleKey isEqualToString:@"glass"]) {
        vc = [DAIGlassTheme createSettingsViewController];
    }
    if (!vc) {
        [self presentFromTopViewController];
        return;
    }
    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭" style:UIBarButtonItemStyleDone target:vc action:@selector(dai_dismissQuickModal)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [top presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [DAIConfig pluginDisplayName];
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"完成" style:UIBarButtonItemStyleDone target:self action:@selector(closeSelf)];
    [self refreshAmberHeroHeader];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [DAITheme applyAmberStyleToViewController:self];
    [self refreshAmberHeroHeader];
    [self.tableView reloadData];
}

- (void)refreshAmberHeroHeader {
    DAIConfig *cfg = [DAIConfig shared];
    NSMutableArray<NSString *> *pills = [NSMutableArray array];
    NSInteger pbCnt = [cfg activePlaybackFeatureCount];
    [pills addObject:(pbCnt > 0 ? [NSString stringWithFormat:@"播放增强 %ld", (long)pbCnt] : @"播放增强")];
    [pills addObject:(cfg.recallGuardEnabled ? @"防撤回已开" : @"防撤回")];
    [pills addObject:(cfg.pluginEnabled ? @"悬浮球已开" : @"悬浮球")];
    [pills addObject:([DAIJokerProfile isCurrentlyActive] ? @"伪装生效中" : @"伪装主页")];
    self.tableView.tableHeaderView = [DAITheme buildHubHeroHeaderWithWidth:self.view.bounds.size.width
                                                               versionText:[NSString stringWithFormat:@"v%@", [DAIConfig pluginVersion]]
                                                               statusPills:pills];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = [DAITheme cardBg];
    cell.tintColor = [DAITheme amberAccent];
    UIView *selBg = [[UIView alloc] init];
    selBg.backgroundColor = [DAITheme cardHighlightBg];
    cell.selectedBackgroundView = selBg;
    if ([cell.accessoryView isKindOfClass:[UISwitch class]]) {
        ((UISwitch *)cell.accessoryView).onTintColor = [DAITheme amberAccent];
    }
}

- (void)toggleQuickFloatingBall:(UISwitch *)sw {
    DAIConfig *cfg = [DAIConfig shared];
    cfg.pluginEnabled = sw.on;
    if (sw.on) cfg.hasAcceptedNotice = YES;
    [DAIFloatingButton syncVisibilityWithConfig];
    [self refreshAmberHeroHeader];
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

- (void)closeSelf { [self dismissViewControllerAnimated:YES completion:nil]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"快捷悬浮窗";
    if (section == 1) return @"功能列表";
    return @"配置与帮助";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"开启后在屏幕边缘显示小熊快捷悬浮球，轻点一键呼出全部核心功能，长按弹出液态玻璃视频倍速菜单。";
    if (section == 1) return @"刷视频时长按画面也可呼出快捷卡片；也可以从抖音「设置」或小熊悬浮球进入本面板。";
    return @"有 Bug 反馈或功能建议，欢迎关注 TG 频道 https://t.me/HJJHleper（点「关于与声明」可一键跳转或复制）。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    return section == 1 ? 17 : 5;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];

    if (indexPath.section == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"显示快捷悬浮球";
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        cell.textLabel.textColor = [DAITheme primaryText];
        cell.detailTextLabel.text = @"点按呼出快捷功能中心 · 长按选择视频倍速";
        cell.detailTextLabel.textColor = cfg.pluginEnabled ? [DAITheme amberLightText] : [DAITheme secondaryText];
        cell.imageView.image = DAISymbolImage(@"circle.grid.3x3.circle.fill", [DAITheme amberAccent]);
        cell.accessoryView = [DAITheme amberSwitchOn:cfg.pluginEnabled target:self action:@selector(toggleQuickFloatingBall:)];
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        cell.textLabel.textColor = [DAITheme primaryText];

        if (indexPath.row == 0) {
            cell.textLabel.text = @"作品数据";
            cell.detailTextLabel.text = @"播放 / 点赞 / 属地 / 主页链接 / 下载原画";
            cell.detailTextLabel.textColor = [DAITheme amberLightText];
            cell.imageView.image = DAISymbolImage(@"chart.bar.doc.horizontal.fill", [DAITheme amberAccent]);
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"播放增强";
            BOOL active = ([cfg activePlaybackFeatureCount] > 0);
            cell.detailTextLabel.text = active
                ? [NSString stringWithFormat:@"已启用：%@", [DAIPlaybackEnhance summaryTextForCurrentConfig]]
                : @"自动连播 / 默认倍速 / 沉浸全屏 / 过滤流";
            cell.detailTextLabel.textColor = active ? [DAITheme amberLightText] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"bolt.circle.fill", [DAITheme amberAccent]);
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"消息防撤回";
            cell.detailTextLabel.text = cfg.recallGuardEnabled
                ? [DAIRecallGuard summaryTextForCurrentConfig]
                : @"保留撤回内容 · 琥珀标签 · 撤回档案";
            cell.detailTextLabel.textColor = cfg.recallGuardEnabled ? [DAITheme amberLightText] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"lock.shield.fill", [DAITheme amberAccent]);
        } else if (indexPath.row == 3) {
            cell.textLabel.text = @"无水印保存";
            cell.detailTextLabel.text = @"高清视频 / 全量图集 / 原声 / 头像";
            cell.detailTextLabel.textColor = [DAITheme emeraldAccent];
            cell.imageView.image = DAISymbolImage(@"arrow.down.circle.fill", [DAITheme emeraldAccent]);
        } else if (indexPath.row == 4) {
            cell.textLabel.text = @"AI 助手";
            NSString *curModel = [cfg modelForProvider:cfg.singleProvider];
            cell.detailTextLabel.text = cfg.pluginEnabled
                ? [NSString stringWithFormat:@"已开启 · %@", curModel]
                : @"悬浮球 / 多模型 / 笔记模板 / 历史记录";
            cell.detailTextLabel.textColor = cfg.pluginEnabled ? [DAITheme amberLightText] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"sparkles", [DAITheme amberAccent]);
        } else if (indexPath.row == 5) {
            cell.textLabel.text = @"关注清理";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"停更 %ld 天 · %@ · 安全批量取关", (long)cfg.cleanerInactiveDays, cfg.cleanerExcludeMutualAndClose ? @"排除互关密友" : @"全量扫描"];
            cell.detailTextLabel.textColor = [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"person.crop.circle.badge.minus", [DAITheme coralDanger]);
        } else if (indexPath.row == 6) {
            cell.textLabel.text = @"一键识曲";
            cell.detailTextLabel.text = @"Shazam 声纹识曲 · 跳转音乐平台";
            cell.detailTextLabel.textColor = [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"music.note", [UIColor colorWithRed:0.98 green:0.45 blue:0.65 alpha:1.0]);
        } else if (indexPath.row == 7) {
            cell.textLabel.text = @"伪装主页";
            NSString *jSummary = [DAIJokerProfile activeTargetSummary];
            cell.detailTextLabel.text = jSummary
                ? [NSString stringWithFormat:@"模拟中：%@", jSummary]
                : (cfg.jokerEnabled ? @"已开启 · 浏览他人主页点封面「✦ 伪装」" : @"本机「我」主页模拟，不影响真实资料");
            cell.detailTextLabel.textColor = jSummary ? [DAITheme amberLightText] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"person.2.crop.square.stack.fill", [UIColor colorWithRed:0.65 green:0.55 blue:0.98 alpha:1.0]);
        } else if (indexPath.row == 8) {
            cell.textLabel.text = @"本地刷礼";
            BOOL active = [DAILiveLocalGift isCurrentlyActive];
            cell.detailTextLabel.text = [DAILiveLocalGift summaryTextForCurrentConfig];
            cell.detailTextLabel.textColor = active ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"gift.fill", [DAITheme amberAccent]);
        } else if (indexPath.row == 9) {
            cell.textLabel.text = @"防误触与直播人数";
            BOOL active = ([DAIConfirmGuard hasAnyConfirmEnabled] || cfg.liveRealtimeViewerCountEnabled);
            cell.detailTextLabel.text = [DAIConfirmGuard summaryTextForCurrentConfig];
            cell.detailTextLabel.textColor = active ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"hand.raised.circle.fill", [DAITheme emeraldAccent]);
        } else if (indexPath.row == 10) {
            cell.textLabel.text = @"自动续火花";
            cell.detailTextLabel.text = [DAIAutoSpark summaryTextForCurrentConfig];
            cell.detailTextLabel.textColor = cfg.autoSparkEnabled ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"flame.fill", [DAITheme coralDanger]);
        } else if (indexPath.row == 11) {
            cell.textLabel.text = @"发布时间与属地";
            cell.detailTextLabel.text = [DAIVideoMetaLabel summaryTextForCurrentConfig];
            cell.detailTextLabel.textColor = cfg.videoMetaLabelEnabled ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"clock.badge.checkmark.fill", [DAITheme amberAccent]);
        } else if (indexPath.row == 12) {
            cell.textLabel.text = @"秒过小程序广告";
            cell.detailTextLabel.text = [DAIMiniAppAdSkip summaryTextForCurrentConfig];
            cell.detailTextLabel.textColor = cfg.miniAppAdSkipEnabled ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"forward.end.fill", [DAITheme amberAccent]);
        } else if (indexPath.row == 13) {
            cell.textLabel.text = @"顶栏移除";
            cell.detailTextLabel.text = [DAITopBarCleaner summaryTextForCurrentConfig];
            cell.detailTextLabel.textColor = cfg.topBarCleanerEnabled ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"rectangle.topthird.inset.filled", [DAITheme amberAccent]);
        } else if (indexPath.row == 14) {
            cell.textLabel.text = @"自动清理缓存";
            cell.detailTextLabel.text = [DAICacheCleaner summaryTextForCurrentConfig];
            cell.detailTextLabel.textColor = cfg.autoCleanCacheEnabled ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"trash.circle.fill", [DAITheme amberAccent]);
        } else if (indexPath.row == 15) {
            cell.textLabel.text = @"琉璃主题";
            cell.detailTextLabel.text = [DAIGlassTheme summaryTextForCurrentConfig];
            cell.detailTextLabel.textColor = cfg.glassThemeEnabled ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"sparkles.rectangle.stack.fill", [UIColor systemTealColor]);
        } else {
            cell.textLabel.text = @"主页数据自定义";
            cell.detailTextLabel.text = [DAIGlassTheme customProfileStatsSummaryText];
            cell.detailTextLabel.textColor = cfg.customProfileStatsEnabled ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"person.text.rectangle.fill", [DAITheme amberAccent]);
        }
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.textLabel.textColor = [DAITheme primaryText];
    cell.detailTextLabel.textColor = [DAITheme secondaryText];
    if (indexPath.row == 0) {
        cell.textLabel.text = @"解析接口";
        BOOL hasEp = ([DAIConfig shared].workParserEndpoint.length > 0);
        BOOL hasKey = ([DAIConfig shared].workParserApiKey.length > 0);
        if (!hasEp && hasKey) {
            cell.detailTextLabel.text = @"TikHub 已配置";
            cell.detailTextLabel.textColor = [DAITheme emeraldAccent];
        } else if (hasEp) {
            cell.detailTextLabel.text = hasKey ? @"自定义（含 Key）" : @"自定义已配置";
            cell.detailTextLabel.textColor = [DAITheme emeraldAccent];
        } else {
            cell.detailTextLabel.text = @"填 1 个 Key 查播放量";
            cell.detailTextLabel.textColor = [DAITheme secondaryText];
        }
        cell.imageView.image = DAISymbolImage(@"link.circle.fill", [DAITheme amberAccent]);
    } else if (indexPath.row == 1) {
        cell.textLabel.text = @"使用说明";
        cell.imageView.image = DAISymbolImage(@"book.fill", [DAITheme amberAccent]);
    } else if (indexPath.row == 2) {
        cell.textLabel.text = @"更新日志";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"v%@", [DAIConfig pluginVersion]];
        cell.detailTextLabel.textColor = [DAITheme emeraldAccent];
        cell.imageView.image = DAISymbolImage(@"clock.arrow.circlepath", [DAITheme emeraldAccent]);
    } else if (indexPath.row == 3) {
        cell.textLabel.text = @"关于与声明";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"v%@", [DAIConfig pluginVersion]];
        cell.detailTextLabel.textColor = [DAITheme amberLightText];
        cell.imageView.image = DAISymbolImage(@"info.circle.fill", [DAITheme amberAccent]);
    } else {
        cell.textLabel.text = @"运行诊断";
        cell.imageView.image = DAISymbolImage(@"stethoscope", [DAITheme emeraldAccent]);
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) return;
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            [self dismissViewControllerAnimated:YES completion:^{
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [DAIWorkInspector presentForCurrentVideo];
                });
            }];
        } else if (indexPath.row == 1) {
            [self.navigationController pushViewController:[[DAIPlaybackSettingsViewController alloc] init] animated:YES];
        } else if (indexPath.row == 2) {
            [self.navigationController pushViewController:[[DAIRecallSettingsViewController alloc] init] animated:YES];
        } else if (indexPath.row == 3) {
            [self dismissViewControllerAnimated:YES completion:^{
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [DAIMediaSaver presentForCurrentVideo];
                });
            }];
        } else if (indexPath.row == 4) {
            [self.navigationController pushViewController:[[DAIAIHubSettingsViewController alloc] init] animated:YES];
        } else if (indexPath.row == 5) {
            [self.navigationController pushViewController:[[DAICleanerConfigViewController alloc] init] animated:YES];
        } else if (indexPath.row == 6) {
            [self.navigationController pushViewController:[[DAIMusicConfigViewController alloc] init] animated:YES];
        } else if (indexPath.row == 7) {
            [self.navigationController pushViewController:[[DAIJokerSettingsViewController alloc] init] animated:YES];
        } else if (indexPath.row == 8) {
            [self.navigationController pushViewController:[DAILiveLocalGift createSettingsViewController] animated:YES];
        } else if (indexPath.row == 9) {
            [self.navigationController pushViewController:[DAIConfirmGuard createSettingsViewController] animated:YES];
        } else if (indexPath.row == 10) {
            [self.navigationController pushViewController:[DAIAutoSpark createSettingsViewController] animated:YES];
        } else if (indexPath.row == 11) {
            [self.navigationController pushViewController:[DAIVideoMetaLabel createSettingsViewController] animated:YES];
        } else if (indexPath.row == 12) {
            [self.navigationController pushViewController:[DAIMiniAppAdSkip createSettingsViewController] animated:YES];
        } else if (indexPath.row == 13) {
            [self.navigationController pushViewController:[DAITopBarCleaner createSettingsViewController] animated:YES];
        } else if (indexPath.row == 14) {
            [self.navigationController pushViewController:[DAICacheCleaner createSettingsViewController] animated:YES];
        } else if (indexPath.row == 15) {
            [self.navigationController pushViewController:[DAIGlassTheme createSettingsViewController] animated:YES];
        } else {
            [self.navigationController pushViewController:[DAIGlassTheme createCustomProfileStatsViewController] animated:YES];
        }
        return;
    }

    if (indexPath.row == 0) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"精确播放量 · 解析接口配置"
                                                                    message:@"只需填入 1 个 TikHub API Key 即可查询任意视频真实播放量（内置官方 + 国内镜像双线路，下方接口 URL 留空即可）。\n\n点「获取 TikHub Key」可直接跳转官网注册获取；如需用自建接口可在第二栏填写自定义 URL。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"TikHub API Key（只填此项即可查播放量）";
            tf.text = [DAIConfig shared].workParserApiKey;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"自定义接口 URL（选填，留空默认用 TikHub）";
            tf.text = [DAIConfig shared].workParserEndpoint;
            tf.keyboardType = UIKeyboardTypeURL;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"🔑 获取 TikHub Key（打开官网）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSURL *u = [NSURL URLWithString:@"https://user.tikhub.io"];
            if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [DAIConfig shared].workParserApiKey = al.textFields.count > 0 ? (al.textFields[0].text ?: @"") : @"";
            [DAIConfig shared].workParserEndpoint = al.textFields.count > 1 ? (al.textFields[1].text ?: @"") : @"";
            [self.tableView reloadData];
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [DAIConfig shared].workParserEndpoint = @"";
            [DAIConfig shared].workParserApiKey = @"";
            [self.tableView reloadData];
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    } else if (indexPath.row == 1) {
        [self.navigationController pushViewController:[[DAIUsageGuideViewController alloc] init] animated:YES];
    } else if (indexPath.row == 2) {
        [self.navigationController pushViewController:[[DAIChangelogViewController alloc] init] animated:YES];
    } else if (indexPath.row == 3) {
        [self.navigationController pushViewController:[[DAIAboutViewController alloc] init] animated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIWindow *win = [DAIVideoExtractor activeKeyWindow];
                if (!win) return;
                NSString *diag = [DAIVideoExtractor dumpRuntimeDiagnostics];
                DAIFloatingCard *card = [DAIFloatingCard showInWindow:win];
                [card showPlainText:diag title:@"抖音 40.6.0 运行时探测"];
            });
        }];
    }
}

@end

@implementation DAIHistoryViewController (ModalDismiss)
- (void)dai_dismissModal { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

@implementation UIViewController (DAIQuickModuleModalDismiss)
- (void)dai_dismissQuickModal { [self dismissViewControllerAnimated:YES completion:nil]; }
@end
