#import "DAISettingsController.h"
#import "DAIAuthorGate.h"
#import "DAIConfig.h"
#import "DAIDiagnosticLog.h"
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
#import "DAIExtraEnhance.h"
#import "DAIRecallGuard.h"
#import "DAIMediaSaver.h"
#import "DAIWorkInspector.h"
#import "DAILiveLocalGift.h"
#import "DAILiveEnhance.h"
#import "DAIConfirmGuard.h"
#import "DAIAutoSpark.h"
#import "DAIVideoMetaLabel.h"
#import "DAIMiniAppAdSkip.h"
#import "DAITopBarCleaner.h"
#import "DAICacheCleaner.h"
#import "DAIUpdateChecker.h"
#import "DAIServerClient.h"
#import "DAIGlassTheme.h"
#import <objc/message.h>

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
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 4 : 3; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [[UISwitch alloc] init];
        sw.onTintColor = DAIAccentTeal();
        if (indexPath.row == 0) {
            c.textLabel.text = @"启用「伪装主页」";
            c.detailTextLabel.text = @"开启后在本机「我」主页显示自定义或一键克隆的资料";
            sw.on = cfg.jokerEnabled;
            [sw addTarget:self action:@selector(toggleJoker:) forControlEvents:UIControlEventValueChanged];
        } else if (indexPath.row == 1) {
            c.textLabel.text = @"他人主页右上角显示「✦ 克隆主页」按钮";
            c.detailTextLabel.text = @"浏览他人主页时在背景图右上角显示快捷克隆入口，可随时关闭";
            sw.on = cfg.jokerShowCloneButton;
            [sw addTarget:self action:@selector(toggleCloneBtn:) forControlEvents:UIControlEventValueChanged];
        } else if (indexPath.row == 2) {
            c.textLabel.text = @"「我」主页下拉刷新恢复原主页";
            c.detailTextLabel.text = @"默认关闭，防止下拉刷新误取消伪装";
            sw.on = cfg.jokerPullRefreshRestore;
            [sw addTarget:self action:@selector(togglePullRestore:) forControlEvents:UIControlEventValueChanged];
        } else {
            c.textLabel.text = @"重启抖音后自动恢复原主页";
            c.detailTextLabel.text = @"默认关闭（重启抖音仍保持伪装，直到手动恢复）";
            sw.on = cfg.jokerAutoRestoreOnRestart;
            [sw addTarget:self action:@selector(toggleAutoRestore:) forControlEvents:UIControlEventValueChanged];
        }
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.accessoryView = sw;
        return c;
    }
    if (indexPath.row == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.textLabel.text = @"🔗 粘贴抖音主页分享链接一键导入克隆";
        c.textLabel.textColor = [DAITheme emeraldAccent];
        c.detailTextLabel.text = @"直接粘贴对方主页分享口令/链接或 UID，自动解析克隆";
        c.detailTextLabel.textColor = [DAITheme secondaryText];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    if (indexPath.row == 1) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.textLabel.text = @"编辑伪装主页资料（头像 / 昵称 / 粉丝 / 获赞）";
        c.textLabel.textColor = DAIAccentTeal();
        NSString *cur = [DAIJokerProfile activeTargetSummary];
        c.detailTextLabel.text = cur ? [NSString stringWithFormat:@"当前模拟中：%@", cur] : @"手动微调本人资料，或去他人主页右上角点「✦ 克隆主页」";
        c.detailTextLabel.textColor = cur ? DAIAccentTeal() : [DAITheme secondaryText];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = @"立即退出伪装 · 恢复本人原主页";
    c.textLabel.textColor = [DAITheme coralDanger];
    return c;
}
- (void)toggleJoker:(UISwitch *)sw {
    [DAIConfig shared].jokerEnabled = sw.on;
    [DAIJokerProfile syncWithConfig];
}
- (void)toggleCloneBtn:(UISwitch *)sw {
    [DAIConfig shared].jokerShowCloneButton = sw.on;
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
        [DAIJokerProfile promptShareLinkCloneFromViewController:self onCloned:^{
            [weakSelf.tableView reloadData];
        }];
    } else if (indexPath.row == 1) {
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
    return @"41.6.0 运行时自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"自动连播直连抖音原生连播引擎并带循环兜底；支持独立设置默认倍速与长按屏幕边缘的自定义快进档位（最高 4.0x）。";
    }
    if (section == 1) {
        return @"过滤仅作用于首页推荐流 AWEHotListDataController 且带防空屏保底，绝不碰私信与全局网络。";
    }
    return @"可随时查看每一条播放增强 Hook 的真实挂载状态与方法签名。";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 11;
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
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            c.textLabel.text = @"长按倍速自定义档位";
            double lp = cfg.playbackLongPressRate;
            c.detailTextLabel.text = (lp >= 1.25) ? [NSString stringWithFormat:@"%.2gx", lp] : @"原生 2.0x";
            c.detailTextLabel.textColor = (lp >= 1.25) ? [DAITheme emeraldAccent] : [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"forward.circle.fill", [DAITheme emeraldAccent]);
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return c;
        }
        if (indexPath.row == 3) {
            UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            c.textLabel.text = @"首页沉浸全屏（透明底栏）";
            c.detailTextLabel.text = @"透明化 AWENormalModeTabBar 背景与毛玻璃遮罩，实时开关";
            c.detailTextLabel.textColor = [DAITheme secondaryText];
            c.imageView.image = DAISymbolImage(@"arrow.up.left.and.arrow.down.right", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackHomeFullscreen target:self action:@selector(toggleFullscreen:)];
            return c;
        }
        if (indexPath.row == 4) {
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
        if (indexPath.row == 5) {
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackPauseOnComment target:self action:@selector(togglePauseOnComment:)];
            return c;
        }
        if (indexPath.row == 6) {
            c.textLabel.text = @"常显视频进度条与时间";
            c.detailTextLabel.text = @"在视频底部贴边常显进度条与 00:00 / 00:00 实时时间";
            c.imageView.image = DAISymbolImage(@"slider.horizontal.3", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackAlwaysShowProgress target:self action:@selector(toggleAlwaysProgress:)];
            return c;
        }
        if (indexPath.row == 7) {
            c.textLabel.text = @"强制最高画质播放";
            c.detailTextLabel.text = @"优先选择最高码率档位（不兼容机型自动回退原生）";
            c.imageView.image = DAISymbolImage(@"4k.tv.fill", [DAITheme emeraldAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackHighestQuality target:self action:@selector(toggleHighestQuality:)];
            return c;
        }
        if (indexPath.row == 8) {
            c.textLabel.text = @"一键纯净清屏模式";
            c.detailTextLabel.text = @"隐藏首页右侧互动栏与左下角文案，沉浸看视频";
            c.imageView.image = DAISymbolImage(@"sparkles.tv.fill", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackCleanScreenEnabled target:self action:@selector(toggleCleanScreen:)];
            return c;
        }
        if (indexPath.row == 9) {
            c.textLabel.text = @"清屏时保留底部进度条";
            c.detailTextLabel.text = @"纯净清屏状态下依然保留进度条与播放时长";
            c.imageView.image = DAISymbolImage(@"rectangle.bottomthird.inset.filled", [DAITheme amberAccent]);
            c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackCleanKeepProgress target:self action:@selector(toggleCleanKeepProgress:)];
            return c;
        }
        c.textLabel.text = @"屏蔽锁屏 NowPlaying 媒体卡片";
        c.detailTextLabel.text = @"拦截抖音向锁屏/控制中心写入播放标题与封面";
        c.imageView.image = DAISymbolImage(@"lock.slash.fill", [DAITheme coralDanger]);
        c.accessoryView = [DAITheme amberSwitchOn:cfg.playbackBlockNowPlaying target:self action:@selector(toggleBlockNowPlaying:)];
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
    c.textLabel.text = @"🔍 查看 41.6.0 播放增强挂载自检";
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
- (void)toggleHighestQuality:(UISwitch *)sw { [DAIConfig shared].playbackHighestQuality = sw.on; [DAIPlaybackEnhance syncLiveUIWithConfig]; }
- (void)toggleCleanScreen:(UISwitch *)sw { [DAIConfig shared].playbackCleanScreenEnabled = sw.on; [DAIPlaybackEnhance syncLiveUIWithConfig]; }
- (void)toggleCleanKeepProgress:(UISwitch *)sw { [DAIConfig shared].playbackCleanKeepProgress = sw.on; [DAIPlaybackEnhance syncLiveUIWithConfig]; }
- (void)toggleBlockNowPlaying:(UISwitch *)sw { [DAIConfig shared].playbackBlockNowPlaying = sw.on; [DAIPlaybackEnhance syncLiveUIWithConfig]; }
- (void)toggleFilterAds:(UISwitch *)sw { [DAIConfig shared].playbackFilterAds = sw.on; }
- (void)toggleFilterLive:(UISwitch *)sw { [DAIConfig shared].playbackFilterLive = sw.on; }

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 1) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择默认播放倍速" message:@"新视频起播时自动生效" preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *rates = @[@1.0, @1.25, @1.5, @2.0, @2.5, @3.0];
        for (NSNumber *rn in rates) {
            double r = rn.doubleValue;
            NSString *title = (fabs(r - 1.0) < 0.05) ? @"1.0x（关闭默认倍速）" : [NSString stringWithFormat:@"%.2gx 播放", r];
            [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [DAIConfig shared].playbackDefaultRate = r;
                [DAIPlaybackEnhance syncLiveUIWithConfig];
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (indexPath.section == 0 && indexPath.row == 2) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"长按快进自定义倍速" message:@"按住视频左右边缘快进时将按此档位播放" preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *rates = @[@0.0, @1.5, @2.0, @2.5, @3.0, @4.0];
        for (NSNumber *rn in rates) {
            double r = rn.doubleValue;
            NSString *title = (r < 1.0) ? @"恢复原生（2.0x）" : [NSString stringWithFormat:@"长按 %.2gx 快进", r];
            [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [DAIConfig shared].playbackLongPressRate = r;
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (indexPath.section == 1 && indexPath.row == 2) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"低赞视频过滤阈值" message:@"首页推荐流自动跳过低于此点赞数的视频" preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSNumber *> *mins = @[@0, @500, @1000, @5000, @10000];
        for (NSNumber *mn in mins) {
            NSInteger m = mn.integerValue;
            NSString *title = (m == 0) ? @"关闭低赞过滤" : [NSString stringWithFormat:@"跳过低于 %ld 赞的视频", (long)m];
            [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [DAIConfig shared].playbackLowLikesMin = m;
                [self.tableView reloadData];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = self.view;
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (indexPath.section == 2) {
        NSString *report = [DAIPlaybackEnhance hookDiagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"播放增强挂载自检" message:report preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制报告" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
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
    return section == 0 ? @"防撤回开关与本地 SQLite 档案馆" : @"41.6.0 运行时自检";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"严格原样透传所有正常私信，绝不影响正常收发；对方撤回时保留气泡、贴「已防撤回」标签并归档到本地 SQLite（最多 2000 条，支持顶部关键词检索）。";
    }
    return @"点此一键查看每条私信防撤回 Hook 的真实挂载状态。";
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
    c.textLabel.text = @"🔍 查看 41.6.0 防撤回挂载状态（自检）";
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
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"私信防撤回挂载自检" message:report preferredStyle:UIAlertControllerStyleAlert];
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
                     @"2. 【抖音设置】：我 → 右上角菜单 → 设置 → 全都能抖音助手。\n"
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
                     @"• 秒过小程序广告：关闭时零挂载；开启后自动触发激励达标并关闭小程序/短剧激励视频广告（支持稳健秒过与极速直过双模式，适配当前抖音 41.6.0）。\n"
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
            @"version": @"v1.0.3 · 首页快捷场景与 41.6.0 适配",
            @"body": @"• 【常用首页】：加入四个可自定义快捷槽位、快捷场景包、当前开关一键存场景、已开启功能计数和双重确认的原生界面还原。\n"
                     @"• 【底栏与玻璃】：新增四套深色玻璃预设、41.6.0 底栏图标替换和分项隐藏；修正底栏 Hook 链接与预览布局。\n"
                     @"• 【无水印保存】：原生保存入口静默启动本地直链下载，失败后自动请求备用解析；图集支持大图左右翻页、缩略图、多选和实况配对保存。\n"
                     @"• 【直播间】：购物车、福袋红包、小时榜横幅、最高画质分开控制，聊天公屏保持可见。\n"
                     @"• 【修复与日志】：修复基类页面生命周期 Hook 的递归风险、主页模型字段兼容和 41.6.0 交互签名；配置备份、运行日志和主题文件统一放入 QuanDouNeng 目录。"
        },
        @{
            @"version": @"v1.0.2 · 清晰度与下载大修 + 对接国内云端服务器",
            @"body": @"• 【修复 · 弹窗与悬浮窗太透明】：启动须知弹窗、无水印下载卡片与设置面板全面升级为 92%~94% 高对比深色磨砂底，彻底解决文字透底看不清\n"
                     @"• 【修复 · 无水印保存失败】：参考开源 DYYY 41.6 方案改用原生网络会话 + ImageIO 解码兼容抖音 WebP/HEIC 图集与新版实况照片，修复头像提取并自动隐藏无资源按钮\n"
                     @"• 【修复 · 小程序跳广告只生效一次】：改用短冷却防抖并在关闭广告后重置标记，连续多次开广告均可稳定秒过\n"
                     @"• 【修复 · 主页下拉异常】：去掉主页强刷干扰并新增「粘贴主页分享链接一键导入克隆」\n"
                     @"• 【修复 · 底栏消失】：底栏药丸改用高对比深色磨砂胶囊，不再把底栏刷隐形\n"
                     @"• 【新增 · 国内云端服务】：正式接入服务器更新下发（含 SHA-256 校验）、作者公告弹窗与云端主题热切换"
        },
        @{
            @"version": @"v1.0.1 · 全都能抖音助手 首发全功能版",
            @"body": @"• 【视觉重构】：全系一、二级设置页统一升级为液态玻璃半透明材质，顶部常驻全局搜索，底部悬浮 4 分栏导航（播放外观 / 媒体下载 / 社交互动 / 工具关于）\n"
                     @"• 【关注解锁与频道】：接入关注作者 @TOPgghY 真机检测解锁门禁；留言反馈与版本公告统一迁至官方 TG 频道（国内更新服务器预留接口，待配置）\n"
                     @"• 【无水印媒体与评论保存】：修复抖音 41.6.0 长按菜单挂载，补齐点击原生「保存本地」拦截转无水印；新增视频多画质切换、图集网格多选、实况 LivePhoto 保存，以及评论区图片/表情包长按无水印保存（支持动图）\n"
                     @"• 【伪装主页升级】：支持自定义本人获赞与粉丝数，并在他人主页背景图右上角新增「✦ 克隆主页」一键按钮（含头像与背景图，设置内可随时关闭）\n"
                     @"• 【播放、底栏与直播增强】：新增底栏指定按钮隐藏（商城/同城/朋友/+拍摄/消息/红点）、直播间清屏/去挂件/自动原画、长按快进自定义倍速（最高 4.0x）、强制最高画质、一键清屏与屏蔽锁屏 NowPlaying\n"
                     @"• 【安全与工具】：消息防撤回升级为本地 SQLite 归档检索；API Key 迁入系统 Keychain；新增配置 JSON 剪贴板/文件导入导出备份与 41.6.0 真机命中探测日志"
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
    if (section == 0) return @"全都能抖音助手 · 适配抖音 41.6.0 与 iOS 14.0+ / iOS 27，零越狱依赖。留言反馈与更新公告请加入官方 TG 频道。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 6;
    if (section == 1) return 3;
    return 1;
}

- (void)toggleAutoUpdate:(UISwitch *)sw {
    [DAIConfig shared].autoCheckUpdateEnabled = sw.on;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        if (indexPath.row == 5) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"启动自动更新提示";
            cell.detailTextLabel.text = @"接入国内更新服务器后，有新版本将自动弹窗提示";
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
            cell.textLabel.text = @"版本与署名";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"v%@", [DAIConfig pluginVersion]];
            cell.imageView.image = DAISymbolImage(@"tag.fill", DAIAccentTeal());
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"构建时间";
            cell.detailTextLabel.text = [[DAIConfig buildTimeString] stringByReplacingOccurrencesOfString:@"_" withString:@" "];
            cell.imageView.image = DAISymbolImage(@"hammer.fill", [UIColor systemOrangeColor]);
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 3) {
            cell.textLabel.text = @"官方 TG 频道（留言与更新）";
            cell.detailTextLabel.text = @"点此加入 / 复制";
            cell.detailTextLabel.textColor = [DAITheme amberLightText];
            cell.imageView.image = DAISymbolImage(@"paperplane.fill", [DAITheme amberAccent]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"检查更新提示";
            cell.detailTextLabel.text = self.isCheckingUpdate ? @"检测中…" : @"查看更新状态";
            cell.detailTextLabel.textColor = self.isCheckingUpdate ? [DAITheme amberLightText] : [DAITheme emeraldAccent];
            cell.imageView.image = DAISymbolImage(@"icloud.and.arrow.down.fill", [DAITheme emeraldAccent]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"使用须知与免责声明";
            cell.detailTextLabel.text = @"查看免责条款、隐私承诺与 TG 频道";
            cell.detailTextLabel.textColor = [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"doc.text.fill", DAIAccentTeal());
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"使用说明";
            cell.detailTextLabel.text = @"长按视频菜单、全部核心功能与常见问题";
            cell.detailTextLabel.textColor = [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"book.fill", [UIColor systemIndigoColor]);
        } else {
            cell.textLabel.text = @"更新日志";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"查看 v%@ 起的版本更新记录", [DAIConfig pluginVersion]];
            cell.detailTextLabel.textColor = [DAITheme secondaryText];
            cell.imageView.image = DAISymbolImage(@"clock.arrow.circlepath", [DAITheme emeraldAccent]);
        }
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = @"恢复默认设置";
    cell.textLabel.textColor = [DAITheme coralDanger];
    cell.detailTextLabel.text = @"可选择保留已填 API Key 或全部重置";
    cell.detailTextLabel.textColor = [DAITheme secondaryText];
    cell.imageView.image = DAISymbolImage(@"arrow.counterclockwise", [DAITheme coralDanger]);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 3) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"官方 TG 频道（留言与更新）"
                                                                    message:[NSString stringWithFormat:@"欢迎加入 TG 频道留言反馈与获取版本更新：\n%@", kDAITelegramChannelURL]
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"打开 TG 频道" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSURL *u = [NSURL URLWithString:kDAITelegramChannelURL];
            if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"复制频道链接" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = kDAITelegramChannelURL;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 0 && indexPath.row == 4) {
        if (self.isCheckingUpdate) return;
        self.isCheckingUpdate = YES;
        [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        __weak typeof(self) weakSelf = self;
        [DAIUpdateChecker checkManuallyFromViewController:self completion:^{
            if (!weakSelf) return;
            weakSelf.isCheckingUpdate = NO;
            [weakSelf.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:4 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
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

#pragma mark - 9. Privacy, Copyable Log & 1.2.0 4-Tab Liquid Glass Hub with Search & Author Gate

@interface DAIPrivacyCommentSettingsVC : DAIAmberBaseTableViewController
@end

@implementation DAIPrivacyCommentSettingsVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"私信隐私与评论增强"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"私信隐私保护";
    if (section == 1) return @"评论增强与系统杂项";
    return @"41.6.0 真机命中日志";
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    if (section == 1) return 3;
    return 1;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIConfig *cfg = [DAIConfig shared];
    if (indexPath.section == 2) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.textLabel.text = @"🔍 查看隐私 / 评论图 / 屏蔽更新 命中日志";
        c.textLabel.textColor = [DAITheme emeraldAccent];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    c.detailTextLabel.textColor = [DAITheme secondaryText];
    if (indexPath.section == 0 && indexPath.row == 0) {
        c.textLabel.text = @"屏蔽私信已读回执";
        c.detailTextLabel.text = @"查看私信时拦截向对方上报已读状态";
        c.accessoryView = [DAITheme amberSwitchOn:cfg.privacyBlockReadReceipt target:self action:@selector(toggleReadReceipt:)];
    } else if (indexPath.section == 0 && indexPath.row == 1) {
        c.textLabel.text = @"隐藏「正在输入…」状态";
        c.detailTextLabel.text = @"打字时不向聊天对方推送正在输入提示";
        c.accessoryView = [DAITheme amberSwitchOn:cfg.privacyHideTypingStatus target:self action:@selector(toggleHideTyping:)];
    } else if (indexPath.section == 1 && indexPath.row == 0) {
        c.textLabel.text = @"评论区图片 / 表情包长按无水印保存";
        c.detailTextLabel.text = @"长按评论图片或动图表情包弹出无水印原图保存菜单";
        c.accessoryView = [DAITheme amberSwitchOn:cfg.commentMediaSaveEnabled target:self action:@selector(toggleCommentMedia:)];
    } else if (indexPath.section == 1 && indexPath.row == 1) {
        c.textLabel.text = @"复制评论自动去掉 @用户名";
        c.detailTextLabel.text = @"复制评论文本时自动过滤开头的 @ 提及前缀";
        c.accessoryView = [DAITheme amberSwitchOn:cfg.commentCopyStripAt target:self action:@selector(toggleStripAt:)];
    } else {
        c.textLabel.text = @"屏蔽抖音官方版本更新弹窗";
        c.detailTextLabel.text = @"拦截抖音冷启动版本更新提示框";
        c.accessoryView = [DAITheme amberSwitchOn:cfg.blockDouyinUpdateEnabled target:self action:@selector(toggleBlockUpdate:)];
    }
    return c;
}
- (void)toggleReadReceipt:(UISwitch *)sw { [DAIConfig shared].privacyBlockReadReceipt = sw.on; }
- (void)toggleHideTyping:(UISwitch *)sw { [DAIConfig shared].privacyHideTypingStatus = sw.on; }
- (void)toggleCommentMedia:(UISwitch *)sw { [DAIConfig shared].commentMediaSaveEnabled = sw.on; }
- (void)toggleStripAt:(UISwitch *)sw { [DAIConfig shared].commentCopyStripAt = sw.on; }
- (void)toggleBlockUpdate:(UISwitch *)sw { [DAIConfig shared].blockDouyinUpdateEnabled = sw.on; }
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 2) {
        NSString *rep = [DAIExtraEnhance hookDiagnosticReport];
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"隐私 / 评论 / 更新 命中日志" message:rep preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"复制" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = rep;
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}
@end

#pragma mark - 9.1 Config JSON Local Backup & Restore (剪贴板 / 文件)

@interface DAIConfigBackupViewController : DAIAmberBaseTableViewController <UIDocumentPickerDelegate>
@end

@implementation DAIConfigBackupViewController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"配置导入与导出备份"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"导出当前配置（JSON）" : @"恢复已备份配置";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"为保护账号安全，导出 JSON 自动排除 AI API Key、解析密钥与私信撤回记录，仅备份功能开关与视觉参数。";
    return @"导入后将立即同步悬浮球、液态玻璃底栏、播放增强与直播间设置。";
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 2; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    c.detailTextLabel.textColor = [DAITheme secondaryText];
    if (indexPath.section == 0 && indexPath.row == 0) {
        c.textLabel.text = @"导出配置 JSON 到剪贴板";
        c.detailTextLabel.text = @"一键复制全部开关配置，方便跨设备粘贴恢复";
        c.imageView.image = DAISymbolImage(@"doc.on.clipboard.fill", [DAITheme amberAccent]);
    } else if (indexPath.section == 0 && indexPath.row == 1) {
        c.textLabel.text = @"导出为 .json 备份文件";
        c.detailTextLabel.text = @"通过系统分享存入「文件」App 或隔空投送";
        c.imageView.image = DAISymbolImage(@"square.and.arrow.up.fill", [DAITheme emeraldAccent]);
    } else if (indexPath.section == 1 && indexPath.row == 0) {
        c.textLabel.text = @"从剪贴板导入配置 JSON";
        c.detailTextLabel.text = @"读取剪贴板中的 JSON 文本并应用";
        c.imageView.image = DAISymbolImage(@"arrow.down.doc.fill", [DAITheme amberAccent]);
    } else {
        c.textLabel.text = @"从本地 .json 文件导入配置";
        c.detailTextLabel.text = @"打开系统「文件」选择器载入备份文件";
        c.imageView.image = DAISymbolImage(@"folder.fill", [DAITheme emeraldAccent]);
    }
    return c;
}
- (void)applyImportedJSON:(NSString *)jsonStr {
    NSError *err = nil;
    BOOL ok = [[DAIConfig shared] importSettingsFromJSONString:jsonStr error:&err];
    if (ok) {
        [DAIFloatingButton syncVisibilityWithConfig];
        [DAIGlassTheme refreshAllVisibleTargets];
        [DAIPlaybackEnhance syncLiveUIWithConfig];
        [DAILiveEnhance syncLiveUIWithConfig];
        [DAIJokerProfile syncWithConfig];
    }
    UIAlertController *al = [UIAlertController alertControllerWithTitle:(ok ? @"✅ 配置导入成功" : @"❌ 导入失败")
                                                                message:(ok ? @"全部功能开关与主题参数已即时恢复生效。" : (err.localizedDescription ?: @"JSON 内容格式不正确"))
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:al animated:YES completion:nil];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 0) {
        NSString *json = [[DAIConfig shared] exportSettingsJSONString];
        [UIPasteboard generalPasteboard].string = json;
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"✅ 已导出到剪贴板"
                                                                    message:[NSString stringWithFormat:@"共 %lu 字符（已自动脱敏，不含 API Key）。", (unsigned long)json.length]
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    } else if (indexPath.section == 0 && indexPath.row == 1) {
        NSString *json = [[DAIConfig shared] exportSettingsJSONString];
        NSString *fname = [NSString stringWithFormat:@"QuanDouNeng_v%@_backup.json", [DAIConfig pluginVersion]];
        NSString *backupDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/QuanDouNeng/Backups"];
        [[NSFileManager defaultManager] createDirectoryAtPath:backupDir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *path = [backupDir stringByAppendingPathComponent:fname];
        NSError *writeError = nil;
        [json writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&writeError];
        if (writeError) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导出失败" message:writeError.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
        UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
        avc.popoverPresentationController.sourceView = self.view;
        [self presentViewController:avc animated:YES completion:nil];
    } else if (indexPath.section == 1 && indexPath.row == 0) {
        NSString *clip = [UIPasteboard generalPasteboard].string ?: @"";
        [self applyImportedJSON:clip];
    } else {
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.json", @"public.plain-text"]
                                                                                                        inMode:UIDocumentPickerModeImport];
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    }
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject;
    if (!u) return;
    BOOL scoped = [u startAccessingSecurityScopedResource];
    NSString *text = [NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:nil];
    if (scoped) [u stopAccessingSecurityScopedResource];
    [self applyImportedJSON:text ?: @""];
}
@end

@interface DAICopyableRunLogViewController : UIViewController
@end

@implementation DAICopyableRunLogViewController {
    UITextView *_logTextView;
    UIButton *_scanButton;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"运行日志（可复制）";
    [DAITheme applyAmberStyleToViewController:self];
    [DAIDiagnosticLog recordEvent:@"打开可复制运行日志"];

    UIBarButtonItem *clearItem = [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                                                  style:UIBarButtonItemStylePlain
                                                                 target:self
                                                                 action:@selector(confirmClearLog)];
    self.navigationItem.rightBarButtonItem = clearItem;

    UIStackView *actions = [[UIStackView alloc] init];
    actions.translatesAutoresizingMaskIntoConstraints = NO;
    actions.axis = UILayoutConstraintAxisHorizontal;
    actions.distribution = UIStackViewDistributionFillEqually;
    actions.spacing = 8.0;
    UIButton *(^button)(NSString *, SEL) = ^UIButton *(NSString *title, SEL action) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:title forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        b.backgroundColor = [DAITheme cardBg];
        b.layer.cornerRadius = 10.0;
        [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    _scanButton = button(@"全量扫描抖音接口", @selector(scanInterfaces));
    UIButton *copyButton = button(@"复制日志", @selector(copyLog));
    UIButton *exportButton = button(@"导出 .txt 文件", @selector(shareLog));
    [actions addArrangedSubview:_scanButton];
    [actions addArrangedSubview:copyButton];
    [actions addArrangedSubview:exportButton];
    [self.view addSubview:actions];

    _logTextView = [[UITextView alloc] initWithFrame:CGRectZero];
    _logTextView.translatesAutoresizingMaskIntoConstraints = NO;
    _logTextView.editable = NO;
    _logTextView.selectable = YES;
    _logTextView.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    _logTextView.textColor = [DAITheme primaryText];
    _logTextView.backgroundColor = [DAITheme cardBg];
    _logTextView.layer.cornerRadius = 14.0;
    _logTextView.layer.borderWidth = 0.6;
    _logTextView.layer.borderColor = [DAITheme cardBorder].CGColor;
    _logTextView.textContainerInset = UIEdgeInsetsMake(14, 12, 14, 12);
    [self.view addSubview:_logTextView];
    [NSLayoutConstraint activateConstraints:@[
        [_logTextView.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:12],
        [_logTextView.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-12],
        [actions.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:12],
        [actions.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-12],
        [actions.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
        [actions.heightAnchor constraintEqualToConstant:40],
        [_logTextView.topAnchor constraintEqualToAnchor:actions.bottomAnchor constant:10],
        [_logTextView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12]
    ]];
}

- (void)scanInterfaces {
    _scanButton.enabled = NO;
    [_scanButton setTitle:@"扫描中…" forState:UIControlStateNormal];
    [DAIDiagnosticLog runFullDouyinHookInterfaceScanWithCompletion:^(NSString *report, NSString *savedFilePath) {
        self->_logTextView.text = report;
        self->_scanButton.enabled = YES;
        [self->_scanButton setTitle:@"全量扫描抖音接口" forState:UIControlStateNormal];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"扫描完成" message:savedFilePath ? [NSString stringWithFormat:@"报告已自动保存：%@", savedFilePath.lastPathComponent] : @"扫描完成，但报告文件保存失败。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _logTextView.text = [DAIDiagnosticLog copyableReport];
}

- (void)copyLog {
    [UIPasteboard generalPasteboard].string = [DAIDiagnosticLog copyableReport];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"日志已复制"
                                                                message:@"已复制到剪贴板，不含账号、消息正文、媒体内容或 API Key。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)confirmClearLog {
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"清空运行日志？"
                                                                message:@"清空后无法恢复。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        [DAIDiagnosticLog clear];
        self->_logTextView.text = [DAIDiagnosticLog copyableReport];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)shareLog {
    NSString *report = [DAIDiagnosticLog copyableReport];
    NSString *directory = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/QuanDouNeng/Logs"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [directory stringByAppendingPathComponent:@"diagnostic_report.txt"];
    NSError *error = nil;
    [report writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error];
    if (error) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"日志导出失败" message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    activity.popoverPresentationController.sourceView = self.view;
    activity.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:activity animated:YES completion:nil];
}

@end

@interface DAIWorkspaceFilesViewController : DAIAmberBaseTableViewController
@property (nonatomic, copy) NSArray<NSArray<NSDictionary *> *> *filesBySection;
@end

@implementation DAIWorkspaceFilesViewController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"本地文件与导出";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                                                           target:self
                                                                                           action:@selector(refreshFiles)];
    [self refreshFiles];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshFiles];
}

- (void)refreshFiles {
    NSString *root = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/QuanDouNeng"];
    NSArray<NSString *> *directories = @[@"Backups", @"Logs", @"Themes"];
    NSMutableArray<NSArray<NSDictionary *> *> *groups = [NSMutableArray arrayWithCapacity:directories.count];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *directory in directories) {
        NSString *path = [root stringByAppendingPathComponent:directory];
        NSArray<NSString *> *names = [fm contentsOfDirectoryAtPath:path error:nil] ?: @[];
        NSMutableArray<NSDictionary *> *files = [NSMutableArray array];
        for (NSString *name in names) {
            NSString *fullPath = [path stringByAppendingPathComponent:name];
            BOOL isDirectory = NO;
            if (![fm fileExistsAtPath:fullPath isDirectory:&isDirectory] || isDirectory) continue;
            NSDictionary *attributes = [fm attributesOfItemAtPath:fullPath error:nil] ?: @{};
            [files addObject:@{
                @"name": name,
                @"path": fullPath,
                @"size": attributes[NSFileSize] ?: @0,
                @"date": attributes[NSFileModificationDate] ?: [NSDate distantPast]
            }];
        }
        [files sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [b[@"date"] compare:a[@"date"]];
        }];
        [groups addObject:[files copy]];
    }
    self.filesBySection = [groups copy];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"配置备份 · Backups", @"运行日志 · Logs", @"皮肤与壁纸 · Themes"][MIN(section, 2)];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0 ? @"点按文件可通过系统分享菜单导出或存入「文件」App。" : nil;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSArray *files = self.filesBySection.count > section ? self.filesBySection[section] : @[];
    return MAX(1, (NSInteger)files.count);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSArray *files = self.filesBySection.count > indexPath.section ? self.filesBySection[indexPath.section] : @[];
    if (files.count == 0) {
        cell.textLabel.text = @"暂无文件";
        cell.detailTextLabel.text = @"文件生成或导入后会显示在这里";
        cell.textLabel.textColor = [DAITheme secondaryText];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *entry = files[(NSUInteger)indexPath.row];
    unsigned long long bytes = [entry[@"size"] unsignedLongLongValue];
    cell.textLabel.text = entry[@"name"];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@",
                                 [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile],
                                 [NSDateFormatter localizedStringFromDate:entry[@"date"] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle]];
    cell.detailTextLabel.textColor = [DAITheme secondaryText];
    cell.imageView.image = DAISymbolImage(@"doc.fill", [DAITheme emeraldAccent]);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray *files = self.filesBySection.count > indexPath.section ? self.filesBySection[indexPath.section] : @[];
    if (indexPath.row >= files.count) return;
    NSURL *url = [NSURL fileURLWithPath:files[(NSUInteger)indexPath.row][@"path"]];
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    activity.popoverPresentationController.sourceView = cell ?: self.view;
    activity.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:activity animated:YES completion:nil];
}
@end

@interface DAIHubItemSpec : NSObject
@property (nonatomic, assign) NSInteger tabIndex; // 0:常用 1:美化 2:视频 3:社交 4:系统
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *keywords;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, strong) UIColor *iconTint;
@property (nonatomic, copy) NSString *(^subtitleProvider)(void);
@property (nonatomic, copy, nullable) BOOL (^switchGetter)(void);
@property (nonatomic, copy, nullable) void (^switchSetter)(BOOL on);
@property (nonatomic, copy, nullable) void (^tapAction)(UIViewController *host);
@end

@implementation DAIHubItemSpec
@end

@interface DAIShortcutSceneBuilderVC : UITableViewController
@property (nonatomic, strong) NSArray<DAIHubItemSpec *> *switchItems;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedIDs;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, copy) void (^onSave)(NSString *title, NSArray<NSString *> *itemIDs);
- (instancetype)initWithSwitchItems:(NSArray<DAIHubItemSpec *> *)items selectedIDs:(NSArray<NSString *> *)selectedIDs onSave:(void (^)(NSString *, NSArray<NSString *> *))onSave;
@end

@implementation DAIShortcutSceneBuilderVC

- (instancetype)initWithSwitchItems:(NSArray<DAIHubItemSpec *> *)items selectedIDs:(NSArray<NSString *> *)selectedIDs onSave:(void (^)(NSString *, NSArray<NSString *> *))onSave {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _switchItems = items;
        _selectedIDs = [NSMutableSet setWithArray:selectedIDs ?: @[]];
        _onSave = [onSave copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"编辑快捷场景包";
    [DAITheme applyAmberStyleToViewController:self];
    [DAITheme applyAmberStyleToTableView:self.tableView];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"取消" style:UIBarButtonItemStylePlain target:self action:@selector(cancelTapped)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存" style:UIBarButtonItemStyleDone target:self action:@selector(saveTapped)];

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 62.0)];
    self.nameField = [[UITextField alloc] initWithFrame:CGRectMake(18.0, 10.0, MAX(200.0, header.bounds.size.width - 36.0), 42.0)];
    self.nameField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.nameField.placeholder = @"给这个场景包起个名字";
    self.nameField.textColor = [DAITheme primaryText];
    self.nameField.backgroundColor = [DAITheme cardBg];
    self.nameField.layer.cornerRadius = 12.0;
    self.nameField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12.0, 1.0)];
    self.nameField.leftViewMode = UITextFieldViewModeAlways;
    [header addSubview:self.nameField];
    self.tableView.tableHeaderView = header;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
}

- (void)cancelTapped { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)saveTapped {
    NSString *title = [self.nameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (title.length == 0 || self.selectedIDs.count == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"还差一点" message:(title.length == 0 ? @"请先填写场景名称。" : @"至少勾选一个开关。") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (self.onSave) self.onSave(title, self.selectedIDs.allObjects);
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)self.switchItems.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DAIHubItemSpec *item = self.switchItems[(NSUInteger)indexPath.row];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = item.title;
    cell.detailTextLabel.text = item.subtitleProvider ? item.subtitleProvider() : @"";
    cell.detailTextLabel.numberOfLines = 2;
    [DAITheme styleCell:cell];
    UISwitch *sw = [DAITheme amberSwitchOn:[self.selectedIDs containsObject:item.itemId] target:self action:@selector(itemSwitchChanged:)];
    sw.tag = indexPath.row;
    cell.accessoryView = sw;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)itemSwitchChanged:(UISwitch *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.switchItems.count) return;
    NSString *itemID = self.switchItems[(NSUInteger)sender.tag].itemId;
    if (sender.on) [self.selectedIDs addObject:itemID];
    else [self.selectedIDs removeObject:itemID];
}

@end

@interface DAIHubRootViewController : UIViewController <UITableViewDelegate, UITableViewDataSource, UISearchBarDelegate, UIDocumentPickerDelegate>
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIVisualEffectView *floatingTabBar;
@property (nonatomic, strong) NSArray<UIButton *> *tabButtons;
@property (nonatomic, strong) NSArray<DAIHubItemSpec *> *allItems;
@property (nonatomic, strong) NSArray<DAIHubItemSpec *> *filteredItems;
@property (nonatomic, assign) NSInteger selectedTabIndex;
@property (nonatomic, assign) BOOL isSearching;
@property (nonatomic, strong, nullable) UIView *authorGateOverlay;
@property (nonatomic, strong, nullable) UIView *homeDashboardHeader;
@property (nonatomic, assign) NSInteger themeImportMode;
@end

@implementation DAIHubRootViewController

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [NSString stringWithFormat:@"%@ v%@", [DAIConfig pluginDisplayName], [DAIConfig pluginVersion]];
    [DAITheme applyAmberStyleToViewController:self];
    [DAIDiagnosticLog recordEvent:@"打开 5 底栏设置中心"];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"完成"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(closeHub)];

    [self buildAllItemSpecs];
    [self setupSearchAndTable];
    [self setupLiquidGlassTabBar];
    [self selectTabIndex:0 animated:NO];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleAuthorDidUnlock)
                                                 name:DAIAuthorGateDidUnlockNotification
                                               object:nil];

    if (![DAIAuthorGate isUnlocked]) {
        [self showAuthorFollowGateOverlay];
    }
}

- (void)handleAuthorDidUnlock {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.authorGateOverlay removeFromSuperview];
        self.authorGateOverlay = nil;
        [self.tableView reloadData];
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [DAITheme applyAmberStyleToViewController:self];
    [self.tableView reloadData];
    [self refreshTabHeader];
}

- (void)closeHub {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (DAIHubItemSpec *)makeItemTab:(NSInteger)tab
                             id:(NSString *)iid
                          title:(NSString *)title
                       keywords:(NSString *)kw
                           icon:(NSString *)icon
                           tint:(UIColor *)tint
                       subtitle:(NSString *(^)(void))sub
                            tap:(void (^)(UIViewController *host))tap {
    DAIHubItemSpec *s = [[DAIHubItemSpec alloc] init];
    NSDictionary<NSString *, NSNumber *> *tabByID = @{
        @"floating_ball": @4, @"remote_themes": @1, @"glass_theme": @1, @"glass_tabbar": @1,
        @"bar_hide_friends": @1, @"playback_auto_play": @2, @"playback_high_quality": @2,
        @"live_hide_cart": @2, @"live_hide_red_envelope": @2, @"live_hide_hour_rank": @2, @"live_quality": @2,
        @"social_read_receipt": @3, @"social_joker": @3, @"social_local_gift": @3, @"playback": @2,
        @"topbar": @1, @"bottombar": @1, @"live_enhance": @2, @"video_meta": @2, @"miniapp_ad": @2,
        @"media_saver": @2, @"work_inspector": @2, @"music_recog": @2, @"direct_save": @2,
        @"comment_media_save": @2, @"parser_api": @4, @"recall_guard": @3, @"privacy_comment": @3,
        @"joker_profile": @3, @"custom_stats": @3, @"live_gift": @3, @"confirm_guard": @3,
        @"auto_spark": @3, @"follow_cleaner": @3, @"ai_hub": @4, @"server_notice": @4,
        @"config_backup": @4, @"cache_clean": @4, @"author_follow": @4, @"run_log": @4,
        @"runtime_probe": @4, @"usage_guide": @4, @"changelog": @4, @"about": @4
    };
    s.tabIndex = tabByID[iid] ? tabByID[iid].integerValue : tab;
    s.itemId = iid;
    s.title = title;
    s.keywords = kw ?: @"";
    s.iconName = icon;
    s.iconTint = tint ?: [DAITheme amberAccent];
    s.subtitleProvider = sub;
    s.tapAction = tap;
    return s;
}

- (DAIHubItemSpec *)makeSwitchTab:(NSInteger)tab
                               id:(NSString *)iid
                            title:(NSString *)title
                         keywords:(NSString *)kw
                             icon:(NSString *)icon
                             tint:(UIColor *)tint
                         subtitle:(NSString *(^)(void))sub
                           getter:(BOOL (^)(void))getter
                           setter:(void (^)(BOOL on))setter {
    DAIHubItemSpec *s = [self makeItemTab:tab id:iid title:title keywords:kw icon:icon tint:tint subtitle:sub tap:nil];
    s.switchGetter = getter;
    s.switchSetter = setter;
    return s;
}

- (void)buildAllItemSpecs {
    NSMutableArray<DAIHubItemSpec *> *items = [NSMutableArray array];

    [items addObject:[self makeItemTab:1 id:@"beauty_hub" title:@"抖音美化与皮肤商店（库洛米 / 液态玻璃 / ZIP 皮肤 / 壁纸）"
                              keywords:@"美化 皮肤 库洛米 液态玻璃 ZIP 壁纸"
                                  icon:@"paintpalette.fill" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return @"皮肤预设、ZIP 导入与壁纸"; }
                                   tap:^(UIViewController *host) {
                                       Class beautyClass = NSClassFromString(@"DAIBeautyHubViewController");
                                       UIViewController *beautyVC = beautyClass ? [[beautyClass alloc] init] : [DAIGlassTheme createSettingsViewController];
                                       [host.navigationController pushViewController:beautyVC animated:YES];
                                   }]];

    // ================= Tab 0: 播放与外观 =================
    [items addObject:[self makeSwitchTab:0 id:@"floating_ball" title:@"显示快捷悬浮球"
                                keywords:@"悬浮球 快捷 倍速 小熊 浮窗"
                                    icon:@"circle.grid.3x3.circle.fill" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return @"点按呼出功能中心 · 长按呼出液态倍速菜单"; }
                                  getter:^BOOL{ return [DAIConfig shared].pluginEnabled; }
                                  setter:^(BOOL on) {
                                      DAIConfig *c = [DAIConfig shared];
                                      c.pluginEnabled = on;
                                      if (on) c.hasAcceptedNotice = YES;
                                      [DAIFloatingButton syncVisibilityWithConfig];
                                      [DAIDiagnosticLog recordEvent:(on ? @"快捷悬浮球已开启" : @"快捷悬浮球已关闭")];
                                  }]];

    [items addObject:[self makeSwitchTab:1 id:@"glass_tabbar" title:@"液态玻璃底栏"
                                keywords:@"美化 液态玻璃 底栏"
                                    icon:@"rectangle.bottomthird.inset.filled" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return @"只调整底栏材质，保留五个原生按钮"; }
                                  getter:^BOOL{ return [DAIConfig shared].glassTabBarEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].glassTabBarEnabled = on; [DAIGlassTheme refreshAllVisibleTargets]; }]];

    [items addObject:[self makeSwitchTab:1 id:@"bar_hide_friends" title:@"隐藏底栏朋友入口"
                                keywords:@"美化 底栏 朋友 隐藏"
                                    icon:@"person.2.slash.fill" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return @"隐藏朋友按钮，不影响其他底栏入口"; }
                                  getter:^BOOL{ return [DAIConfig shared].bottomBarHideFriends; }
                                  setter:^(BOOL on) { DAIConfig *c = [DAIConfig shared]; c.bottomBarHideFriends = on; c.bottomBarCleanerEnabled = on || c.bottomBarHideShop || c.bottomBarHideNearby || c.bottomBarHideShootPlus || c.bottomBarHideMessage; }]];

    [items addObject:[self makeSwitchTab:2 id:@"playback_auto_play" title:@"自动连播"
                                keywords:@"视频 连播 自动播放"
                                    icon:@"forward.end.fill" tint:[DAITheme emeraldAccent]
                                subtitle:^NSString *{ return @"播放结束后自动进入下一条"; }
                                  getter:^BOOL{ return [DAIConfig shared].playbackAutoPlayNext; }
                                  setter:^(BOOL on) { [DAIConfig shared].playbackAutoPlayNext = on; }]];

    [items addObject:[self makeSwitchTab:2 id:@"playback_high_quality" title:@"优先最高视频画质"
                                keywords:@"视频 画质 高清"
                                    icon:@"4k.tv.fill" tint:[DAITheme emeraldAccent]
                                subtitle:^NSString *{ return @"优先选择可用的最高码率"; }
                                  getter:^BOOL{ return [DAIConfig shared].playbackHighestQuality; }
                                  setter:^(BOOL on) { [DAIConfig shared].playbackHighestQuality = on; }]];

    [items addObject:[self makeSwitchTab:2 id:@"live_hide_cart" title:@"直播屏蔽购物车"
                                keywords:@"直播 购物车 小黄车"
                                    icon:@"cart.fill" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return @"只隐藏匹配到的购物车浮层"; }
                                  getter:^BOOL{ return [DAIConfig shared].liveHideShoppingCartEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].liveHideShoppingCartEnabled = on; [DAILiveEnhance syncLiveUIWithConfig]; }]];

    [items addObject:[self makeSwitchTab:2 id:@"live_hide_red_envelope" title:@"直播屏蔽福袋红包"
                                keywords:@"直播 福袋 红包 抽奖"
                                    icon:@"gift.slash.fill" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return @"只隐藏匹配到的福袋与红包浮层"; }
                                  getter:^BOOL{ return [DAIConfig shared].liveHideRedEnvelopeEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].liveHideRedEnvelopeEnabled = on; [DAILiveEnhance syncLiveUIWithConfig]; }]];

    [items addObject:[self makeSwitchTab:2 id:@"live_hide_hour_rank" title:@"直播屏蔽小时榜横幅"
                                keywords:@"直播 小时榜 活动 横幅"
                                    icon:@"rectangle.slash.fill" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return @"不隐藏直播公屏聊天"; }
                                  getter:^BOOL{ return [DAIConfig shared].liveHideHourRankBannerEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].liveHideHourRankBannerEnabled = on; [DAILiveEnhance syncLiveUIWithConfig]; }]];

    [items addObject:[self makeSwitchTab:2 id:@"live_quality" title:@"直播自动最高画质"
                                keywords:@"直播 原画 蓝光 画质"
                                    icon:@"4k.tv.fill" tint:[DAITheme emeraldAccent]
                                subtitle:^NSString *{ return @"按可用画质优先选择最高档"; }
                                  getter:^BOOL{ return [DAIConfig shared].liveHighestQualityEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].liveHighestQualityEnabled = on; }]];

    [items addObject:[self makeSwitchTab:3 id:@"social_read_receipt" title:@"私信防已读"
                                keywords:@"社交 私信 已读 隐私"
                                    icon:@"eye.slash.fill" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return @"阻止客户端提交已读回执"; }
                                  getter:^BOOL{ return [DAIConfig shared].privacyBlockReadReceipt; }
                                  setter:^(BOOL on) { [DAIConfig shared].privacyBlockReadReceipt = on; }]];

    [items addObject:[self makeSwitchTab:3 id:@"social_joker" title:@"主页伪装"
                                keywords:@"社交 主页 伪装 克隆"
                                    icon:@"person.crop.square.filled.and.at.rectangle" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return [DAIJokerProfile activeTargetSummary] ?: @"自定义主页资料与本地显示"; }
                                  getter:^BOOL{ return [DAIConfig shared].jokerEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].jokerEnabled = on; }]];

    [items addObject:[self makeSwitchTab:3 id:@"social_local_gift" title:@"本地刷礼"
                                keywords:@"社交 直播 礼物 钻石 财富等级"
                                    icon:@"gift.fill" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return [DAILiveLocalGift summaryTextForCurrentConfig]; }
                                  getter:^BOOL{ return [DAIConfig shared].liveLocalGiftEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].liveLocalGiftEnabled = on; }]];

    [items addObject:[self makeItemTab:0 id:@"remote_themes" title:@"云端 ZIP 皮肤包"
                              keywords:@"云端 主题 皮肤 zip 下载 服务器"
                                  icon:@"paintpalette.fill" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return [DAIServerClient activeThemeSummaryText]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAIServerClient createRemoteThemesViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:0 id:@"glass_theme" title:@"底栏外观与磨砂调节"
                              keywords:@"玻璃 液态 磨砂 透明 底栏 药丸 主题 外观"
                                  icon:@"sparkles.rectangle.stack.fill" tint:[UIColor systemTealColor]
                              subtitle:^NSString *{ return [DAIGlassTheme summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAIGlassTheme createSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:0 id:@"playback" title:@"播放增强"
                              keywords:@"播放 连播 倍速 全屏 透明底栏 进度条 最高画质 HDR 清屏 NowPlaying 广告 过滤"
                                  icon:@"bolt.circle.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [DAIPlaybackEnhance summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIPlaybackSettingsViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:0 id:@"topbar" title:@"顶栏移除"
                              keywords:@"顶栏 净化 隐藏 红点 推荐 关注 商城 直播"
                                  icon:@"rectangle.topthird.inset.filled" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [DAITopBarCleaner summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAITopBarCleaner createSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:0 id:@"bottombar" title:@"底栏按钮隐藏"
                              keywords:@"底栏 导航栏 隐藏 商城 同城 朋友 加号 拍摄 消息 红点"
                                  icon:@"rectangle.bottomthird.inset.filled" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [DAIGlassTheme bottomBarCleanerSummaryText]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAIGlassTheme createBottomBarCleanerSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:0 id:@"live_enhance" title:@"直播间增强（清屏 / 去挂件 / 原画）"
                              keywords:@"直播 清屏 挂件 福袋 购物车 最高画质 原画 蓝光"
                                  icon:@"sparkles.tv.fill" tint:[UIColor systemTealColor]
                              subtitle:^NSString *{ return [DAILiveEnhance summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAILiveEnhance createSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:0 id:@"video_meta" title:@"发布时间与属地"
                              keywords:@"发布时间 IP 属地 城市 标签"
                                  icon:@"clock.badge.checkmark.fill" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return [DAIVideoMetaLabel summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAIVideoMetaLabel createSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:0 id:@"miniapp_ad" title:@"秒过小程序广告"
                              keywords:@"小程序 广告 激励 视频 秒过"
                                  icon:@"forward.end.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [DAIMiniAppAdSkip summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAIMiniAppAdSkip createSettingsViewController] animated:YES];
                                   }]];

    // ================= Tab 1: 媒体与下载 =================
    [items addObject:[self makeItemTab:1 id:@"media_saver" title:@"无水印保存（多画质 / 图集多选 / LivePhoto）"
                              keywords:@"下载 保存 无水印 视频 图集 多选 LivePhoto 实况 批量 原声 头像 画质"
                                  icon:@"arrow.down.circle.fill" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return @"支持多画质切换、图集网格多选、实况 LivePhoto 与批量队列"; }
                                   tap:^(UIViewController *host) {
                                       [host dismissViewControllerAnimated:YES completion:^{
                                           dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                               [DAIMediaSaver presentForCurrentVideo];
                                           });
                                       }];
                                   }]];

    [items addObject:[self makeItemTab:1 id:@"work_inspector" title:@"作品详细数据"
                              keywords:@"作品 数据 播放量 点赞 链接 原画 详情"
                                  icon:@"chart.bar.doc.horizontal.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return @"查看播放/点赞/属地/CDN 参数并一键下载原画"; }
                                   tap:^(UIViewController *host) {
                                       [host dismissViewControllerAnimated:YES completion:^{
                                           dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                               [DAIWorkInspector presentForCurrentVideo];
                                           });
                                       }];
                                   }]];

    [items addObject:[self makeItemTab:1 id:@"music_recog" title:@"一键识曲"
                              keywords:@"识曲 音乐 BGM Shazam 歌名"
                                  icon:@"music.note" tint:[UIColor colorWithRed:0.98 green:0.45 blue:0.65 alpha:1.0]
                              subtitle:^NSString *{ return @"Shazam 声纹识曲 · 一键跳转音乐平台"; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIMusicConfigViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeSwitchTab:1 id:@"direct_save" title:@"抖音原生保存按钮自动转无水印"
                                keywords:@"无水印 直存 原生 下载 拦截 保存本地"
                                    icon:@"tray.and.arrow.down.fill" tint:[DAITheme emeraldAccent]
                                subtitle:^NSString *{ return @"拦截抖音自带「保存本地」按钮直接唤出无水印保存卡片"; }
                                  getter:^BOOL{ return [DAIConfig shared].directSaveNoWatermarkEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].directSaveNoWatermarkEnabled = on; }]];

    [items addObject:[self makeSwitchTab:1 id:@"comment_media_save" title:@"评论区图片 / 表情包无水印保存"
                                keywords:@"评论 图片 表情包 动图 GIF 无水印 长按 保存"
                                    icon:@"photo.on.rectangle.angled" tint:[DAITheme amberAccent]
                                subtitle:^NSString *{ return @"长按评论区图片或动图表情包，弹出无水印原图保存菜单"; }
                                  getter:^BOOL{ return [DAIConfig shared].commentMediaSaveEnabled; }
                                  setter:^(BOOL on) { [DAIConfig shared].commentMediaSaveEnabled = on; }]];

    [items addObject:[self makeItemTab:1 id:@"parser_api" title:@"作品解析接口配置"
                              keywords:@"TikHub 解析 播放量 API Key 接口"
                                  icon:@"link.circle.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{
                                  BOOL hasKey = ([DAIConfig shared].workParserApiKey.length > 0);
                                  BOOL hasEp = ([DAIConfig shared].workParserEndpoint.length > 0);
                                  if (!hasEp && hasKey) return @"TikHub Key 已安全存入 Keychain";
                                  if (hasEp) return hasKey ? @"自定义接口（含 Key）" : @"自定义接口已配置";
                                  return @"配置 TikHub Key 查询任意视频真实播放量";
                              }
                                   tap:^(UIViewController *host) {
                                       UIAlertController *al = [UIAlertController alertControllerWithTitle:@"解析接口配置（Keychain 安全存储）"
                                                                                                   message:@"填入 TikHub API Key 即可查询播放量；密钥自动存入系统 Keychain。"
                                                                                            preferredStyle:UIAlertControllerStyleAlert];
                                       [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                                           tf.placeholder = @"TikHub API Key";
                                           tf.text = [DAIConfig shared].workParserApiKey;
                                       }];
                                       [al addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                                           tf.placeholder = @"自定义 HTTPS 接口 URL（选填）";
                                           tf.text = [DAIConfig shared].workParserEndpoint;
                                       }];
                                       [al addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                                           [DAIConfig shared].workParserApiKey = al.textFields[0].text ?: @"";
                                           [DAIConfig shared].workParserEndpoint = al.textFields[1].text ?: @"";
                                           [((DAIHubRootViewController *)host).tableView reloadData];
                                       }]];
                                       [al addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                                       [host presentViewController:al animated:YES completion:nil];
                                   }]];

    // ================= Tab 2: 社交与消息 =================
    [items addObject:[self makeItemTab:2 id:@"recall_guard" title:@"消息防撤回与 SQLite 归档"
                              keywords:@"防撤回 撤回 私信 归档 搜索 SQLite 聊天"
                                  icon:@"lock.shield.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [DAIRecallGuard summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIRecallSettingsViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:2 id:@"privacy_comment" title:@"私信隐私与评论增强"
                              keywords:@"已读 正在输入 隐私 评论 复制 去@ 屏蔽更新"
                                  icon:@"eye.slash.fill" tint:[UIColor systemIndigoColor]
                              subtitle:^NSString *{
                                  DAIConfig *c = [DAIConfig shared];
                                  return [NSString stringWithFormat:@"屏蔽已读:%@ · 隐藏输入:%@ · 评论去@:%@",
                                          c.privacyBlockReadReceipt ? @"开" : @"关",
                                          c.privacyHideTypingStatus ? @"开" : @"关",
                                          c.commentCopyStripAt ? @"开" : @"关"];
                              }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIPrivacyCommentSettingsVC alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:2 id:@"joker_profile" title:@"伪装主页（右上角一键克隆）"
                              keywords:@"伪装 克隆 主页 昵称 头像 背景图 简介 模拟"
                                  icon:@"person.2.crop.square.stack.fill" tint:[UIColor colorWithRed:0.65 green:0.55 blue:0.98 alpha:1.0]
                              subtitle:^NSString *{
                                  NSString *s = [DAIJokerProfile activeTargetSummary];
                                  if (s) return [NSString stringWithFormat:@"生效中：%@", s];
                                  return [DAIConfig shared].jokerShowCloneButton ? @"他人主页右上角一键克隆已开启（可关闭）" : @"自定义本人资料 / 一键克隆按钮已隐藏";
                              }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIJokerSettingsViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:2 id:@"custom_stats" title:@"主页数据自定义"
                              keywords:@"获赞 关注 粉丝 粉丝团 灯牌 主页数据"
                                  icon:@"person.text.rectangle.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [DAIGlassTheme customProfileStatsSummaryText]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAIGlassTheme createCustomProfileStatsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:2 id:@"live_gift" title:@"本地刷礼"
                              keywords:@"直播 礼物 钻石 刷礼 财富等级"
                                  icon:@"gift.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [DAILiveLocalGift summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAILiveLocalGift createSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:2 id:@"confirm_guard" title:@"防误触与直播人数"
                              keywords:@"防误触 确认 点赞 关注 收藏 直播人数"
                                  icon:@"hand.raised.circle.fill" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return [DAIConfirmGuard summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAIConfirmGuard createSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:2 id:@"auto_spark" title:@"自动续火花"
                              keywords:@"火花 续火花 定时 发送 私信"
                                  icon:@"flame.fill" tint:[DAITheme coralDanger]
                              subtitle:^NSString *{ return [DAIAutoSpark summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAIAutoSpark createSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:2 id:@"follow_cleaner" title:@"关注清理"
                              keywords:@"取关 清理 关注 停更 批量"
                                  icon:@"person.crop.circle.badge.minus" tint:[DAITheme coralDanger]
                              subtitle:^NSString *{
                                  DAIConfig *c = [DAIConfig shared];
                                  return [NSString stringWithFormat:@"停更 %ld 天 · %@ · 安全批量取关", (long)c.cleanerInactiveDays, c.cleanerExcludeMutualAndClose ? @"排除互关密友" : @"全量扫描"];
                              }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAICleanerConfigViewController alloc] init] animated:YES];
                                   }]];

    // ================= Tab 3: 工具与关于 =================
    [items addObject:[self makeItemTab:3 id:@"ai_hub" title:@"AI 视频助手（Keychain 加密）"
                              keywords:@"AI Gemini GPT DeepSeek 总结 笔记 模型 API Key"
                                  icon:@"sparkles" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{
                                  DAIConfig *c = [DAIConfig shared];
                                  return [NSString stringWithFormat:@"当前模型：%@ · 密钥安全存 Keychain", [c modelForProvider:c.singleProvider]];
                              }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIAIHubSettingsViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:3 id:@"server_notice" title:@"作者最新公告与检查更新"
                              keywords:@"公告 更新 服务器 提示 新版本"
                                  icon:@"megaphone.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return @"拉取国内服务器最新作者公告与版本更新"; }
                                   tap:^(UIViewController *host) {
                                       UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"服务器同步" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
                                       [sheet addAction:[UIAlertAction actionWithTitle:@"📢 查看作者最新公告" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                                           [DAIServerClient fetchConfigAndShowAnnouncementIfNeeded:YES fromViewController:host];
                                       }]];
                                       [sheet addAction:[UIAlertAction actionWithTitle:@"⬇️ 检查插件新版本" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                                           [DAIServerClient checkUpdateManuallyFromViewController:host completion:nil];
                                       }]];
                                       [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                                       sheet.popoverPresentationController.sourceView = host.view;
                                       [host presentViewController:sheet animated:YES completion:nil];
                                   }]];

    [items addObject:[self makeItemTab:3 id:@"config_backup" title:@"配置导入与导出备份（JSON）"
                              keywords:@"备份 导出 导入 JSON 剪贴板 文件 迁移"
                                  icon:@"externaldrive.badge.checkmark" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return @"剪贴板 / 文件一键备份与恢复全部开关（自动脱敏不含密钥）"; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIConfigBackupViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:3 id:@"cache_clean" title:@"自动清理缓存"
                              keywords:@"缓存 清理 空间 瘦身 磁盘"
                                  icon:@"trash.circle.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [DAICacheCleaner summaryTextForCurrentConfig]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[DAICacheCleaner createSettingsViewController] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:3 id:@"author_follow" title:@"官方 TG 频道与作者主页"
                              keywords:@"关注 作者 TOPgghY TG Telegram 频道 留言 反馈"
                                  icon:@"paperplane.circle.fill" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{
                                  return [NSString stringWithFormat:@"作者 @%@（已解锁）· 加入 TG 频道留言与更新", kDAIAuthorDouyinHandle];
                              }
                                   tap:^(UIViewController *host) {
                                       UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"官方频道与作者主页"
                                                                                                      message:[NSString stringWithFormat:@"抖音号：@%@\nTG 频道：%@", kDAIAuthorDouyinHandle, kDAITelegramChannelURL]
                                                                                               preferredStyle:UIAlertControllerStyleActionSheet];
                                       [sheet addAction:[UIAlertAction actionWithTitle:@"📣 打开 TG 反馈与更新频道" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                                           [UIPasteboard generalPasteboard].string = kDAITelegramChannelURL;
                                           NSURL *u = [NSURL URLWithString:kDAITelegramChannelURL];
                                           if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
                                       }]];
                                       [sheet addAction:[UIAlertAction actionWithTitle:@"👤 前往作者 @TOPgghY 抖音主页" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                                           [DAIAuthorGate openAuthorProfileInDouyinFromViewController:host];
                                       }]];
                                       [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                                       sheet.popoverPresentationController.sourceView = host.view;
                                       [host presentViewController:sheet animated:YES completion:nil];
                                   }]];

    [items addObject:[self makeItemTab:4 id:@"run_log" title:@"全能日志 · 命中记录与抖音接口全量扫描"
                              keywords:@"全能日志 命中记录 抖音接口 全量扫描 日志 诊断 Hook"
                                  icon:@"doc.on.clipboard.fill" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return @"含隐私/更新/原生保存/直播/底栏真机命中结果与专项类探测"; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAICopyableRunLogViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:4 id:@"workspace_files" title:@"本地文件与系统分享导出"
                              keywords:@"本地文件 目录 备份 日志 皮肤 导出 分享 Backups Logs Themes"
                                  icon:@"folder.badge.gearshape.fill" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return @"查看 QuanDouNeng 目录中的备份、日志、皮肤与壁纸"; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIWorkspaceFilesViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:3 id:@"runtime_probe" title:@"抖音运行时探测"
                              keywords:@"探测 运行时 控制器 41.6.0 直播"
                                  icon:@"stethoscope" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return @"扫描当前界面控制器与抖音运行时类"; }
                                   tap:^(UIViewController *host) {
                                       [DAIDiagnosticLog recordEvent:@"打开抖音运行时探测"];
                                       [host dismissViewControllerAnimated:YES completion:^{
                                           dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                               UIWindow *win = [DAIVideoExtractor activeKeyWindow];
                                               if (!win) return;
                                               NSString *diag = [DAIVideoExtractor dumpRuntimeDiagnostics];
                                               DAIFloatingCard *card = [DAIFloatingCard showInWindow:win];
                                               [card showPlainText:diag title:@"抖音运行时探测"];
                                           });
                                       }];
                                   }]];

    [items addObject:[self makeItemTab:3 id:@"usage_guide" title:@"使用说明"
                              keywords:@"帮助 说明 教程 怎么用"
                                  icon:@"book.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return @"手势入口、悬浮球与真机常见问题"; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIUsageGuideViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:3 id:@"changelog" title:@"更新日志与检查更新"
                              keywords:@"更新 版本 日志"
                                  icon:@"clock.arrow.circlepath" tint:[DAITheme emeraldAccent]
                              subtitle:^NSString *{ return [NSString stringWithFormat:@"当前版本 v%@", [DAIConfig pluginVersion]]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIChangelogViewController alloc] init] animated:YES];
                                   }]];

    [items addObject:[self makeItemTab:3 id:@"about" title:@"关于与声明"
                              keywords:@"关于 声明 开源 重置"
                                  icon:@"info.circle.fill" tint:[DAITheme amberAccent]
                              subtitle:^NSString *{ return [NSString stringWithFormat:@"v%@ · 零越狱依赖 .dylib 构建", [DAIConfig pluginVersion]]; }
                                   tap:^(UIViewController *host) {
                                       [host.navigationController pushViewController:[[DAIAboutViewController alloc] init] animated:YES];
                                   }]];

    self.allItems = [items copy];
    self.filteredItems = @[];
}

- (void)setupSearchAndTable {
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectZero];
    self.searchBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.searchBar.delegate = self;
    self.searchBar.placeholder = @"搜索 60+ 项功能（无水印 / 玻璃 / 防撤回 / 主页）";
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.tintColor = [DAITheme amberAccent];
    self.searchBar.barStyle = UIBarStyleBlack;
    [self.view addSubview:self.searchBar];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.contentInset = UIEdgeInsetsMake(0, 0, 88.0, 0);
    self.tableView.scrollIndicatorInsets = UIEdgeInsetsMake(0, 0, 88.0, 0);
    [DAITheme applyAmberStyleToTableView:self.tableView];
    [self.view addSubview:self.tableView];

    [NSLayoutConstraint activateConstraints:@[
        [self.searchBar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:2.0],
        [self.searchBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:8.0],
        [self.searchBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-8.0],
        [self.searchBar.heightAnchor constraintEqualToConstant:46.0],

        [self.tableView.topAnchor constraintEqualToAnchor:self.searchBar.bottomAnchor constant:2.0],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
}

- (void)setupLiquidGlassTabBar {
    UIVisualEffectView *bar = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.contentView.backgroundColor = [UIColor colorWithRed:0.075 green:0.082 blue:0.110 alpha:0.96];
    bar.layer.cornerRadius = 28.0;
    bar.layer.masksToBounds = YES;
    bar.layer.borderWidth = 0.8;
    bar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    bar.layer.shadowColor = [UIColor blackColor].CGColor;
    bar.layer.shadowOpacity = 0.35f;
    bar.layer.shadowRadius = 14.0;
    bar.layer.shadowOffset = CGSizeMake(0, 6);
    [self.view addSubview:bar];
    self.floatingTabBar = bar;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisHorizontal;
    stack.distribution = UIStackViewDistributionFillEqually;
    stack.alignment = UIStackViewAlignmentFill;
    [bar.contentView addSubview:stack];

    NSArray<NSDictionary *> *tabMeta = @[
        @{@"title": @"常用", @"icon": @"sparkles"},
        @{@"title": @"美化", @"icon": @"paintpalette.fill"},
        @{@"title": @"视频", @"icon": @"play.rectangle.fill"},
        @{@"title": @"社交", @"icon": @"bubble.left.and.bubble.right.fill"},
        @{@"title": @"系统", @"icon": @"slider.horizontal.3"}
    ];

    NSMutableArray<UIButton *> *btns = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)tabMeta.count; i++) {
        NSDictionary *m = tabMeta[(NSUInteger)i];
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.tag = i;
        btn.layer.cornerRadius = 20.0;
        btn.clipsToBounds = YES;
        [btn addTarget:self action:@selector(tabButtonTapped:) forControlEvents:UIControlEventTouchUpInside];

        UIImageView *iv = [[UIImageView alloc] init];
        iv.translatesAutoresizingMaskIntoConstraints = NO;
        iv.tag = 101;
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.image = [DAITheme amberSymbol:m[@"icon"] tint:[DAITheme secondaryText]];
        iv.userInteractionEnabled = NO;
        [btn addSubview:iv];

        UILabel *lbl = [[UILabel alloc] init];
        lbl.translatesAutoresizingMaskIntoConstraints = NO;
        lbl.tag = 102;
        lbl.text = m[@"title"];
        lbl.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
        lbl.textColor = [DAITheme secondaryText];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.userInteractionEnabled = NO;
        [btn addSubview:lbl];

        [NSLayoutConstraint activateConstraints:@[
            [iv.centerXAnchor constraintEqualToAnchor:btn.centerXAnchor],
            [iv.topAnchor constraintEqualToAnchor:btn.topAnchor constant:8.0],
            [iv.widthAnchor constraintEqualToConstant:21.0],
            [iv.heightAnchor constraintEqualToConstant:21.0],
            [lbl.topAnchor constraintEqualToAnchor:iv.bottomAnchor constant:3.0],
            [lbl.leadingAnchor constraintEqualToAnchor:btn.leadingAnchor constant:2.0],
            [lbl.trailingAnchor constraintEqualToAnchor:btn.trailingAnchor constant:-2.0]
        ]];

        [stack addArrangedSubview:btn];
        [btns addObject:btn];
    }
    self.tabButtons = [btns copy];

    [NSLayoutConstraint activateConstraints:@[
        [bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [bar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [bar.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8.0],
        [bar.heightAnchor constraintEqualToConstant:58.0],

        [stack.leadingAnchor constraintEqualToAnchor:bar.contentView.leadingAnchor constant:6.0],
        [stack.trailingAnchor constraintEqualToAnchor:bar.contentView.trailingAnchor constant:-6.0],
        [stack.topAnchor constraintEqualToAnchor:bar.contentView.topAnchor constant:4.0],
        [stack.bottomAnchor constraintEqualToAnchor:bar.contentView.bottomAnchor constant:-4.0]
    ]];
}

- (void)tabButtonTapped:(UIButton *)sender {
    UISelectionFeedbackGenerator *gen = [[UISelectionFeedbackGenerator alloc] init];
    [gen selectionChanged];
    if (self.isSearching) {
        self.searchBar.text = @"";
        self.isSearching = NO;
        [self.searchBar resignFirstResponder];
    }
    [self selectTabIndex:sender.tag animated:YES];
}

- (void)selectTabIndex:(NSInteger)idx animated:(BOOL)animated {
    self.selectedTabIndex = MAX(0, MIN(4, idx));
    NSArray<NSString *> *icons = @[
        @"sparkles",
        @"paintpalette.fill",
        @"play.rectangle.fill",
        @"bubble.left.and.bubble.right.fill",
        @"slider.horizontal.3"
    ];
    for (NSInteger i = 0; i < (NSInteger)self.tabButtons.count; i++) {
        UIButton *btn = self.tabButtons[(NSUInteger)i];
        BOOL active = (i == self.selectedTabIndex);
        UIImageView *iv = (UIImageView *)[btn viewWithTag:101];
        UILabel *lbl = (UILabel *)[btn viewWithTag:102];
        UIColor *tint = active ? [DAITheme amberAccent] : [DAITheme secondaryText];
        iv.image = [DAITheme amberSymbol:icons[(NSUInteger)i] tint:tint];
        lbl.textColor = active ? [DAITheme amberLightText] : [DAITheme secondaryText];
        btn.backgroundColor = active ? [[DAITheme amberAccent] colorWithAlphaComponent:0.18] : [UIColor clearColor];
    }
    [self.tableView reloadData];
    [self refreshTabHeader];
    if (animated && [self.tableView numberOfRowsInSection:0] > 0) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]
                              atScrollPosition:UITableViewScrollPositionTop
                                      animated:NO];
    }
}

- (NSArray<NSString *> *)shortcutKeys {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray<NSString *> *saved = [defaults stringArrayForKey:@"qdn_shortcut_slots_v1"];
    if (saved.count != 4) {
        saved = [defaults stringArrayForKey:@"dai_v103_shortcut_slots"];
        if (saved.count == 4) [defaults setObject:saved forKey:@"qdn_shortcut_slots_v1"];
    }
    if (saved.count == 4) return saved;
    return @[@"playback", @"media_saver", @"ai_hub", @"edit_scenes"];
}

- (NSArray<DAIHubItemSpec *> *)switchItemsForShortcuts {
    NSMutableArray<DAIHubItemSpec *> *items = [NSMutableArray array];
    for (DAIHubItemSpec *item in self.allItems) if (item.switchGetter && item.switchSetter) [items addObject:item];
    return items;
}

- (DAIHubItemSpec *)itemForShortcutKey:(NSString *)key {
    for (DAIHubItemSpec *item in self.allItems) if ([item.itemId isEqualToString:key]) return item;
    return nil;
}

- (void)refreshTabHeader {
    if (!self.tableView || self.isSearching) {
        self.tableView.tableHeaderView = nil;
        return;
    }
    if (self.selectedTabIndex == 0) {
        self.homeDashboardHeader = [self buildHomeDashboardHeader];
        self.tableView.tableHeaderView = self.homeDashboardHeader;
    } else if (self.selectedTabIndex == 1) {
        self.tableView.tableHeaderView = [self buildBeautyPresetHeader];
    } else {
        self.tableView.tableHeaderView = nil;
    }
}

- (UIView *)buildHomeDashboardHeader {
    CGFloat width = MAX(300.0, self.tableView.bounds.size.width);
    CGFloat gap = 10.0;
    CGFloat tileW = floor((width - 36.0 - gap) / 2.0);
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 354.0)];
    header.backgroundColor = [UIColor clearColor];

    UILabel *section = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 4.0, width - 28.0, 22.0)];
    section.text = @"常用快捷 · 长按编辑格子";
    section.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    section.textColor = [DAITheme secondaryText];
    [header addSubview:section];

    NSArray<NSString *> *keys = [self shortcutKeys];
    for (NSInteger i = 0; i < 4; i++) {
        CGFloat x = 14.0 + (i % 2) * (tileW + gap);
        CGFloat y = 32.0 + (i / 2) * 78.0;
        UIButton *tile = [UIButton buttonWithType:UIButtonTypeCustom];
        tile.frame = CGRectMake(x, y, tileW, 70.0);
        tile.tag = i;
        tile.backgroundColor = [DAITheme cardBg];
        tile.layer.cornerRadius = 16.0;
        tile.layer.borderWidth = 0.7;
        tile.layer.borderColor = [DAITheme cardBorder].CGColor;
        tile.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [tile addTarget:self action:@selector(homeTileTapped:) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(homeTileLongPressed:)];
        lp.minimumPressDuration = 0.42;
        [tile addGestureRecognizer:lp];

        NSString *key = keys[(NSUInteger)i];
        NSString *title = @"未设置";
        NSString *subtitle = @"点按运行 · 长按编辑";
        DAIHubItemSpec *item = [self itemForShortcutKey:key];
        if ([key isEqualToString:@"edit_scenes"]) title = @"编辑快捷包";
        else if ([key hasPrefix:@"scene:"]) {
            NSDictionary *scene = [self sceneForKey:key];
            title = scene[@"title"] ?: @"快捷场景包";
            subtitle = @"一键切换一组开关";
        } else if (item) {
            title = item.title;
            subtitle = item.switchGetter ? (item.switchGetter() ? @"当前已开启" : @"当前已关闭") : @"点按打开功能";
        }
        UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 13.0, tileW - 26.0, 23.0)];
        titleLabel.text = title;
        titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        titleLabel.textColor = [DAITheme primaryText];
        titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        titleLabel.userInteractionEnabled = NO;
        [tile addSubview:titleLabel];
        UILabel *subLabel = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 39.0, tileW - 26.0, 18.0)];
        subLabel.text = subtitle;
        subLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
        subLabel.textColor = [DAITheme secondaryText];
        subLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        subLabel.userInteractionEnabled = NO;
        [tile addSubview:subLabel];
        [header addSubview:tile];
    }

    NSArray<NSString *> *capsules = @[@"无水印保存", @"AI 助手", @"编辑快捷包"];
    CGFloat capGap = 8.0;
    CGFloat capW = floor((width - 28.0 - capGap * 2.0) / 3.0);
    for (NSInteger i = 0; i < 3; i++) {
        UIButton *capsule = [UIButton buttonWithType:UIButtonTypeSystem];
        capsule.frame = CGRectMake(14.0 + i * (capW + capGap), 194.0, capW, 36.0);
        capsule.tag = 1000 + i;
        capsule.layer.cornerRadius = 18.0;
        capsule.backgroundColor = [DAITheme cardBg];
        capsule.layer.borderWidth = 0.7;
        capsule.layer.borderColor = [DAITheme cardBorder].CGColor;
        [capsule setTitle:capsules[(NSUInteger)i] forState:UIControlStateNormal];
        [capsule setTitleColor:(i == 0 ? [DAITheme emeraldAccent] : [DAITheme primaryText]) forState:UIControlStateNormal];
        capsule.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        [capsule addTarget:self action:@selector(homeCapsuleTapped:) forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:capsule];
    }

    UIButton *enabled = [UIButton buttonWithType:UIButtonTypeSystem];
    enabled.frame = CGRectMake(14.0, 242.0, width - 28.0, 43.0);
    enabled.layer.cornerRadius = 14.0;
    enabled.backgroundColor = [DAITheme cardBg];
    enabled.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    enabled.contentEdgeInsets = UIEdgeInsetsMake(0, 14.0, 0, 12.0);
    [enabled setTitle:[NSString stringWithFormat:@"已开启的功能  ·  %lu 项  ›", (unsigned long)[self enabledSwitchCount]] forState:UIControlStateNormal];
    [enabled setTitleColor:[DAITheme emeraldAccent] forState:UIControlStateNormal];
    enabled.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [enabled addTarget:self action:@selector(showEnabledFeatures) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:enabled];

    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    reset.frame = CGRectMake(14.0, 297.0, width - 28.0, 43.0);
    reset.layer.cornerRadius = 14.0;
    reset.backgroundColor = [[DAITheme coralDanger] colorWithAlphaComponent:0.12];
    reset.layer.borderWidth = 0.7;
    reset.layer.borderColor = [[DAITheme coralDanger] colorWithAlphaComponent:0.32].CGColor;
    [reset setTitle:@"一键还原原生界面并关闭插件" forState:UIControlStateNormal];
    [reset setTitleColor:[DAITheme coralDanger] forState:UIControlStateNormal];
    reset.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    [reset addTarget:self action:@selector(confirmFullReset) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:reset];
    return header;
}

- (UIView *)buildBeautyPresetHeader {
    CGFloat width = MAX(300.0, self.tableView.bounds.size.width);
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 102.0)];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 3.0, width - 28.0, 22.0)];
    title.text = @"液态玻璃预设 · 高对比 / 底栏保留";
    title.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    title.textColor = [DAITheme secondaryText];
    [header addSubview:title];
    NSArray<NSString *> *names = @[@"露珠清透", @"睡眠液态", @"曜影电影", @"棱镜透镜"];
    CGFloat gap = 7.0;
    CGFloat buttonW = floor((width - 28.0 - gap * 3.0) / 4.0);
    for (NSInteger i = 0; i < 4; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.frame = CGRectMake(14.0 + i * (buttonW + gap), 34.0, buttonW, 42.0);
        button.tag = i;
        button.layer.cornerRadius = 13.0;
        button.backgroundColor = [DAITheme cardBg];
        button.layer.borderWidth = 0.7;
        button.layer.borderColor = [DAITheme cardBorder].CGColor;
        [button setTitle:names[(NSUInteger)i] forState:UIControlStateNormal];
        [button setTitleColor:[DAITheme primaryText] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
        [button addTarget:self action:@selector(applyGlassPreset:) forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:button];
    }
    UIButton *zip = [UIButton buttonWithType:UIButtonTypeSystem];
    zip.frame = CGRectMake(14.0, 80.0, (width - 36.0) * 0.5, 32.0);
    [zip setTitle:@"导入本地 ZIP 主题" forState:UIControlStateNormal];
    [zip setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
    zip.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    [zip addTarget:self action:@selector(importZipThemeTapped) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:zip];
    UIButton *wallpaper = [UIButton buttonWithType:UIButtonTypeSystem];
    wallpaper.frame = CGRectMake(22.0 + (width - 36.0) * 0.5, 80.0, (width - 36.0) * 0.5, 32.0);
    [wallpaper setTitle:@"选择主页 / 消息壁纸" forState:UIControlStateNormal];
    [wallpaper setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
    wallpaper.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    [wallpaper addTarget:self action:@selector(importWallpaperTapped) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:wallpaper];
    return header;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.isSearching) return;
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    if (header && width > 0.0 && fabs(header.frame.size.width - width) > 0.5) {
        [self refreshTabHeader];
    }
}

- (NSUInteger)enabledSwitchCount {
    NSUInteger count = 0;
    for (DAIHubItemSpec *item in [self switchItemsForShortcuts]) if (item.switchGetter()) count++;
    return count;
}

- (NSDictionary *)sceneForKey:(NSString *)key {
    if (![key hasPrefix:@"scene:"]) return nil;
    NSString *sceneID = [key substringFromIndex:6];
    for (NSDictionary *scene in [[NSUserDefaults standardUserDefaults] arrayForKey:@"dai_v103_quick_scenes"] ?: @[]) {
        if ([scene[@"id"] isEqualToString:sceneID]) return scene;
    }
    return nil;
}

- (void)homeTileTapped:(UIButton *)sender {
    NSArray<NSString *> *keys = [self shortcutKeys];
    if (sender.tag >= 0 && sender.tag < (NSInteger)keys.count) [self runShortcutKey:keys[(NSUInteger)sender.tag]];
}

- (void)homeTileLongPressed:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan && [recognizer.view isKindOfClass:[UIButton class]]) {
        [self editShortcutAtIndex:((UIButton *)recognizer.view).tag];
    }
}

- (void)homeCapsuleTapped:(UIButton *)sender {
    if (sender.tag == 1000) [self runShortcutKey:@"media_saver"];
    else if (sender.tag == 1001) [self runShortcutKey:@"ai_hub"];
    else [self showSceneEditorMenu];
}

- (void)runShortcutKey:(NSString *)key {
    if ([key isEqualToString:@"edit_scenes"]) { [self showSceneEditorMenu]; return; }
    if ([key hasPrefix:@"scene:"]) { [self runSceneKey:key]; return; }
    DAIHubItemSpec *item = [self itemForShortcutKey:key];
    if (!item) return;
    if (item.switchGetter && item.switchSetter) {
        item.switchSetter(!item.switchGetter());
        [self refreshTabHeader];
        return;
    }
    if (item.tapAction) item.tapAction(self);
}

- (void)editShortcutAtIndex:(NSInteger)slot {
    if (slot < 0 || slot > 3) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"编辑快捷格子 %ld", (long)slot + 1] message:@"选择一个功能或快捷场景包。" preferredStyle:UIAlertControllerStyleActionSheet];
    for (DAIHubItemSpec *item in self.allItems) {
        [sheet addAction:[UIAlertAction actionWithTitle:item.title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSMutableArray *keys = [[self shortcutKeys] mutableCopy];
            keys[(NSUInteger)slot] = item.itemId;
            [[NSUserDefaults standardUserDefaults] setObject:keys forKey:@"qdn_shortcut_slots_v1"];
            [self refreshTabHeader];
        }]];
    }
    for (NSDictionary *scene in [[NSUserDefaults standardUserDefaults] arrayForKey:@"dai_v103_quick_scenes"] ?: @[]) {
        NSString *sceneKey = [@"scene:" stringByAppendingString:scene[@"id"] ?: @""];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"场景包：%@", scene[@"title"] ?: @"未命名"] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSMutableArray *keys = [[self shortcutKeys] mutableCopy];
            keys[(NSUInteger)slot] = sceneKey;
            [[NSUserDefaults standardUserDefaults] setObject:keys forKey:@"qdn_shortcut_slots_v1"];
            [self refreshTabHeader];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"新建快捷场景包" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { [self presentSceneBuilderWithSelectedIDs:@[]]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"不绑定功能" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        NSMutableArray *keys = [[self shortcutKeys] mutableCopy]; keys[(NSUInteger)slot] = @"";
        [[NSUserDefaults standardUserDefaults] setObject:keys forKey:@"qdn_shortcut_slots_v1"];
        [self refreshTabHeader];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width * 0.5, self.view.bounds.size.height * 0.5, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showSceneEditorMenu {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"快捷场景包" message:@"可以勾选多个开关，或把当前已开启的开关保存成一包。" preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"新建场景包（勾选开关）" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { [self presentSceneBuilderWithSelectedIDs:@[]]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"保存当前已开启的开关" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSMutableArray *selected = [NSMutableArray array];
        for (DAIHubItemSpec *item in [self switchItemsForShortcuts]) if (item.switchGetter()) [selected addObject:item.itemId];
        [self presentSceneBuilderWithSelectedIDs:selected];
    }]];
    for (NSDictionary *scene in [[NSUserDefaults standardUserDefaults] arrayForKey:@"dai_v103_quick_scenes"] ?: @[]) {
        NSString *key = [@"scene:" stringByAppendingString:scene[@"id"] ?: @""];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"运行：%@", scene[@"title"] ?: @"未命名"] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { [self runSceneKey:key]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width * 0.5, self.view.bounds.size.height * 0.5, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentSceneBuilderWithSelectedIDs:(NSArray<NSString *> *)selectedIDs {
    DAIShortcutSceneBuilderVC *builder = [[DAIShortcutSceneBuilderVC alloc] initWithSwitchItems:[self switchItemsForShortcuts] selectedIDs:selectedIDs onSave:^(NSString *title, NSArray<NSString *> *itemIDs) {
        NSMutableArray *scenes = [[[NSUserDefaults standardUserDefaults] arrayForKey:@"dai_v103_quick_scenes"] mutableCopy] ?: [NSMutableArray array];
        [scenes addObject:@{@"id": [NSUUID UUID].UUIDString, @"title": title, @"keys": itemIDs}];
        [[NSUserDefaults standardUserDefaults] setObject:scenes forKey:@"dai_v103_quick_scenes"];
        [self refreshTabHeader];
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:builder];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [DAITheme applyLiquidGlassBackdropToNavigationController:nav];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)runSceneKey:(NSString *)key {
    NSDictionary *scene = [self sceneForKey:key];
    NSArray<NSString *> *itemIDs = scene[@"keys"];
    if (itemIDs.count == 0) return;
    BOOL turnOn = NO;
    for (NSString *itemID in itemIDs) {
        DAIHubItemSpec *item = [self itemForShortcutKey:itemID];
        if (item.switchGetter && !item.switchGetter()) { turnOn = YES; break; }
    }
    for (NSString *itemID in itemIDs) {
        DAIHubItemSpec *item = [self itemForShortcutKey:itemID];
        if (item.switchGetter && item.switchSetter) item.switchSetter(turnOn);
    }
    [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"快捷场景包%@：%@", turnOn ? @"开启" : @"关闭", scene[@"title"] ?: @""]];
    [self.tableView reloadData];
    [self refreshTabHeader];
}

- (void)showEnabledFeatures {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (DAIHubItemSpec *item in [self switchItemsForShortcuts]) if (item.switchGetter()) [titles addObject:item.title];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"已开启的功能（%lu 项）", (unsigned long)titles.count] message:titles.count ? [titles componentsJoinedByString:@"\n"] : @"目前没有已开启的开关。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmFullReset {
    UIAlertController *first = [UIAlertController alertControllerWithTitle:@"准备还原原生界面" message:@"将关闭所有插件开关、隐藏悬浮球，并清除插件主题颜色和本地 Themes 目录。" preferredStyle:UIAlertControllerStyleAlert];
    [first addAction:[UIAlertAction actionWithTitle:@"继续" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        UIAlertController *second = [UIAlertController alertControllerWithTitle:@"最后确认" message:@"确认立即关闭插件并清理已导入的本地皮肤包？" preferredStyle:UIAlertControllerStyleAlert];
        [second addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [second addAction:[UIAlertAction actionWithTitle:@"立即还原" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) { [self performFullReset]; }]];
        [self presentViewController:second animated:YES completion:nil];
    }]];
    [first addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:first animated:YES completion:nil];
}

- (void)performFullReset {
    DAIConfig *cfg = [DAIConfig shared];
    for (DAIHubItemSpec *item in [self switchItemsForShortcuts]) if (item.switchSetter) item.switchSetter(NO);
    NSArray<NSString *> *keys = @[@"pluginEnabled", @"glassThemeEnabled", @"glassMessagePageEnabled", @"glassProfilePageEnabled", @"glassTabBarEnabled", @"glassMessageQuickBarEnabled", @"glassProfileHideVisitor", @"glassProfileHideShortcuts", @"glassProfileHideBannerCard", @"playbackAutoPlayNext", @"playbackHomeFullscreen", @"playbackPinchGuard", @"playbackPauseOnComment", @"playbackAlwaysShowProgress", @"playbackFilterAds", @"playbackFilterLive", @"playbackHighestQuality", @"playbackCleanScreenEnabled", @"playbackBlockNowPlaying", @"privacyBlockReadReceipt", @"privacyHideTypingStatus", @"commentCopyStripAt", @"commentMediaSaveEnabled", @"blockDouyinUpdateEnabled", @"directSaveNoWatermarkEnabled", @"bottomBarCleanerEnabled", @"bottomBarHideShop", @"bottomBarHideNearby", @"bottomBarHideFriends", @"bottomBarHideShootPlus", @"bottomBarHideMessage", @"bottomBarHideRedDot", @"bottomBarReplaceIcons", @"liveCleanScreenEnabled", @"liveHideWidgetsEnabled", @"liveHideShoppingCartEnabled", @"liveHideRedEnvelopeEnabled", @"liveHideHourRankBannerEnabled", @"liveHighestQualityEnabled", @"liveLocalGiftEnabled", @"confirmFollowEnabled", @"confirmLikeEnabled", @"confirmCollectEnabled", @"autoSparkEnabled", @"miniAppAdSkipEnabled", @"topBarCleanerEnabled", @"autoCleanCacheEnabled", @"recallGuardEnabled", @"jokerEnabled", @"customProfileStatsEnabled"];
    for (NSString *key in keys) @try { [cfg setValue:@NO forKey:key]; } @catch (__unused NSException *e) {}
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"dai_remote_active_theme_colors"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"dai_v103_custom_wallpaper_path"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"dai_remote_active_theme_id"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"dai_remote_active_theme_name"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"dai_remote_active_theme_ver"];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    for (NSString *key in defaults.dictionaryRepresentation.allKeys) {
        if ([key hasPrefix:@"qdn_"]) [defaults removeObjectForKey:key];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"QDNResetAllUIAndSkinsNotification" object:nil];
    Class skinManager = NSClassFromString(@"DAIDouyinSkinManager");
    SEL resetSkins = NSSelectorFromString(@"resetAllSkins");
    if ([skinManager respondsToSelector:resetSkins]) {
        ((void (*)(id, SEL))objc_msgSend)(skinManager, resetSkins);
    }
    NSString *themePath = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/QuanDouNeng/Themes"];
    [[NSFileManager defaultManager] removeItemAtPath:themePath error:nil];
    [DAIFloatingButton syncVisibilityWithConfig];
    [DAIGlassTheme refreshAllVisibleTargets];
    [DAILiveEnhance syncLiveUIWithConfig];
    [DAIDiagnosticLog recordEvent:@"一键还原原生界面：全部插件开关已关闭，清理本地主题目录"];
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

- (void)applyGlassPreset:(UIButton *)sender {
    static NSArray<NSNumber *> *opacities;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ opacities = @[@0.76, @0.60, @0.48, @0.67]; });
    DAIConfig *cfg = [DAIConfig shared];
    cfg.glassThemeEnabled = YES;
    cfg.glassTabBarEnabled = YES;
    cfg.glassMaterialStyle = MAX(0, MIN(3, sender.tag));
    cfg.glassOpacityLevel = [opacities[(NSUInteger)MAX(0, MIN(3, sender.tag))] doubleValue];
    [DAIGlassTheme installIfEnabled];
    [DAIGlassTheme refreshAllVisibleTargets];
    [self.tableView reloadData];
    [self refreshTabHeader];
}

- (void)importZipThemeTapped {
    self.themeImportMode = 1;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.zip-archive"] inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)importWallpaperTapped {
    self.themeImportMode = 2;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.image"] inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *source = urls.firstObject;
    if (!source) return;
    BOOL scoped = [source startAccessingSecurityScopedResource];
    NSString *directory = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/QuanDouNeng/Themes"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *suffix = (self.themeImportMode == 1) ? @"zip" : (source.pathExtension.length ? source.pathExtension : @"img");
    NSString *filename = (self.themeImportMode == 1) ? [NSString stringWithFormat:@"theme_%@.%@", [NSUUID UUID].UUIDString, suffix] : [NSString stringWithFormat:@"wallpaper_%@.%@", [NSUUID UUID].UUIDString, suffix];
    NSString *destination = [directory stringByAppendingPathComponent:filename];
    NSError *error = nil;
    [[NSFileManager defaultManager] copyItemAtURL:source toURL:[NSURL fileURLWithPath:destination] error:&error];
    if (scoped) [source stopAccessingSecurityScopedResource];
    NSString *message = error ? [NSString stringWithFormat:@"导入失败：%@", error.localizedDescription] : (self.themeImportMode == 1 ? @"主题 ZIP 已复制到 Documents/QuanDouNeng/Themes。" : @"壁纸文件已复制到 Documents/QuanDouNeng/Themes。");
    if (!error && self.themeImportMode == 2) {
        [[NSUserDefaults standardUserDefaults] setObject:destination forKey:@"dai_v103_custom_wallpaper_path"];
        [DAIGlassTheme installIfEnabled];
        [DAIGlassTheme syncCustomWallpaper];
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:error ? @"导入未完成" : @"已导入" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Author Follow Hard Lock Gate (需真机检测到关注 @TOPgghY 才可解锁进入)

- (void)showAuthorFollowGateOverlay {
    if (self.authorGateOverlay) return;
    UIView *backdrop = [[UIView alloc] initWithFrame:self.view.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.72];
    [self.view addSubview:backdrop];
    self.authorGateOverlay = backdrop;

    UIVisualEffectView *card = [DAIGlassTheme makeGlassEffectViewWithCornerRadius:24.0 style:0];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [backdrop addSubview:card];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;
    titleLbl.text = @"关注作者抖音 · 解锁插件";
    titleLbl.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightBold];
    titleLbl.textColor = [UIColor whiteColor];
    titleLbl.textAlignment = NSTextAlignmentCenter;
    [card.contentView addSubview:titleLbl];

    UILabel *msgLbl = [[UILabel alloc] init];
    msgLbl.translatesAutoresizingMaskIntoConstraints = NO;
    msgLbl.numberOfLines = 0;
    msgLbl.textAlignment = NSTextAlignmentCenter;
    msgLbl.font = [UIFont systemFontOfSize:13.6];
    msgLbl.textColor = [UIColor colorWithWhite:0.92 alpha:0.92];
    msgLbl.text = [NSString stringWithFormat:@"欢迎使用「%@ v%@」\n\n请先关注作者抖音（@%@），点关注后将自动实时检测并永久解锁全部功能；未关注无法进入插件。\n（若之前已关注，点击下方按钮打开一次作者主页即可自动识别解锁）",
                   [DAIConfig pluginDisplayName], [DAIConfig pluginVersion], kDAIAuthorDouyinHandle];
    [card.contentView addSubview:msgLbl];

    UIButton *followBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    followBtn.translatesAutoresizingMaskIntoConstraints = NO;
    followBtn.backgroundColor = [DAITheme amberAccent];
    followBtn.layer.cornerRadius = 13.0;
    [followBtn setTitle:[NSString stringWithFormat:@"前往 @%@ 主页关注", kDAIAuthorDouyinHandle] forState:UIControlStateNormal];
    [followBtn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    followBtn.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
    [followBtn addTarget:self action:@selector(authorGateGoFollow) forControlEvents:UIControlEventTouchUpInside];
    [card.contentView addSubview:followBtn];

    UIButton *confirmBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    confirmBtn.translatesAutoresizingMaskIntoConstraints = NO;
    confirmBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    confirmBtn.layer.cornerRadius = 13.0;
    [confirmBtn setTitle:@"我已关注 · 检测解锁" forState:UIControlStateNormal];
    [confirmBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    confirmBtn.titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    [confirmBtn addTarget:self action:@selector(authorGateConfirm) forControlEvents:UIControlEventTouchUpInside];
    [card.contentView addSubview:confirmBtn];

    UIButton *exitBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    exitBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [exitBtn setTitle:@"暂不解锁 · 关闭面板" forState:UIControlStateNormal];
    [exitBtn setTitleColor:[DAITheme secondaryText] forState:UIControlStateNormal];
    exitBtn.titleLabel.font = [UIFont systemFontOfSize:13.5];
    [exitBtn addTarget:self action:@selector(closeHub) forControlEvents:UIControlEventTouchUpInside];
    [card.contentView addSubview:exitBtn];

    UIButton *diagnosticBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    diagnosticBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [diagnosticBtn setTitle:@"复制排查日志" forState:UIControlStateNormal];
    [diagnosticBtn setTitleColor:[DAITheme amberLightText] forState:UIControlStateNormal];
    diagnosticBtn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    [diagnosticBtn addTarget:self action:@selector(copyAuthorGateDiagnosticLog) forControlEvents:UIControlEventTouchUpInside];
    [card.contentView addSubview:diagnosticBtn];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerYAnchor constraintEqualToAnchor:backdrop.centerYAnchor],
        [card.leadingAnchor constraintEqualToAnchor:backdrop.leadingAnchor constant:24.0],
        [card.trailingAnchor constraintEqualToAnchor:backdrop.trailingAnchor constant:-24.0],

        [titleLbl.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:24.0],
        [titleLbl.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:16.0],
        [titleLbl.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-16.0],

        [msgLbl.topAnchor constraintEqualToAnchor:titleLbl.bottomAnchor constant:12.0],
        [msgLbl.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:18.0],
        [msgLbl.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-18.0],

        [followBtn.topAnchor constraintEqualToAnchor:msgLbl.bottomAnchor constant:20.0],
        [followBtn.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:18.0],
        [followBtn.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-18.0],
        [followBtn.heightAnchor constraintEqualToConstant:44.0],

        [confirmBtn.topAnchor constraintEqualToAnchor:followBtn.bottomAnchor constant:10.0],
        [confirmBtn.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:18.0],
        [confirmBtn.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-18.0],
        [confirmBtn.heightAnchor constraintEqualToConstant:42.0],

        [exitBtn.topAnchor constraintEqualToAnchor:confirmBtn.bottomAnchor constant:8.0],
        [exitBtn.centerXAnchor constraintEqualToAnchor:card.contentView.centerXAnchor],
        [exitBtn.heightAnchor constraintEqualToConstant:32.0],
        [diagnosticBtn.topAnchor constraintEqualToAnchor:exitBtn.bottomAnchor constant:1.0],
        [diagnosticBtn.centerXAnchor constraintEqualToAnchor:card.contentView.centerXAnchor],
        [diagnosticBtn.heightAnchor constraintEqualToConstant:28.0],
        [diagnosticBtn.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-12.0]
    ]];
}

- (void)copyAuthorGateDiagnosticLog {
    NSString *report = [DAIDiagnosticLog copyableReport] ?: @"";
    [UIPasteboard generalPasteboard].string = report;
    UIAlertController *notice = [UIAlertController alertControllerWithTitle:@"已复制"
                                                                    message:@"关注解锁排查日志已复制到剪贴板。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
    [notice addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:notice animated:YES completion:nil];
}

- (void)authorGateGoFollow {
    [DAIAuthorGate openAuthorProfileInDouyinFromViewController:self];
}

- (void)authorGateConfirm {
    if ([DAIAuthorGate recheckLocalFollowState]) {
        [self handleAuthorDidUnlock];
    } else {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"尚未检测到关注状态"
                                                                    message:[NSString stringWithFormat:@"请先点击「前往 @%@ 主页关注」，打开作者主页并点关注后，插件将自动检测并解锁。\n（若之前已经关注，点一次前往作者主页刷新状态即可自动解锁）", kDAIAuthorDouyinHandle]
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"去关注作者" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [DAIAuthorGate openAuthorProfileInDouyinFromViewController:self];
        }]];
        [al addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
    }
}

#pragma mark - Search Bar Delegate

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    NSString *q = [searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if (q.length == 0) {
        self.isSearching = NO;
        self.filteredItems = @[];
    } else {
        self.isSearching = YES;
        NSMutableArray<DAIHubItemSpec *> *res = [NSMutableArray array];
        for (DAIHubItemSpec *item in self.allItems) {
            NSString *sub = item.subtitleProvider ? (item.subtitleProvider() ?: @"") : @"";
            if ([item.title.lowercaseString containsString:q] ||
                [item.keywords.lowercaseString containsString:q] ||
                [sub.lowercaseString containsString:q]) {
                [res addObject:item];
            }
        }
        self.filteredItems = [res copy];
    }
    [self.tableView reloadData];
    [self refreshTabHeader];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (NSArray<DAIHubItemSpec *> *)currentDisplayItems {
    if (self.isSearching) return self.filteredItems;
    NSMutableArray<DAIHubItemSpec *> *list = [NSMutableArray array];
    for (DAIHubItemSpec *item in self.allItems) {
        if (item.tabIndex == self.selectedTabIndex) [list addObject:item];
    }
    return list;
}

#pragma mark - UITableViewDataSource & Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.isSearching) {
        return [NSString stringWithFormat:@"全局搜索结果（命中 %lu 项）", (unsigned long)self.filteredItems.count];
    }
    if (self.selectedTabIndex == 0) return nil;
    NSArray<NSString *> *headers = @[
        @"常用快捷",
        @"抖音界面美化",
        @"视频、下载与直播",
        @"社交与主页",
        @"插件与系统设置"
    ];
    return headers[(NSUInteger)MAX(0, MIN(4, self.selectedTabIndex))];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.isSearching && self.selectedTabIndex == 0) return 0;
    return (NSInteger)[self currentDisplayItems].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray<DAIHubItemSpec *> *items = [self currentDisplayItems];
    DAIHubItemSpec *spec = items[(NSUInteger)indexPath.row];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = spec.title;
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    cell.textLabel.textColor = [DAITheme primaryText];
    cell.detailTextLabel.text = spec.subtitleProvider ? spec.subtitleProvider() : @"";
    cell.detailTextLabel.textColor = [DAITheme secondaryText];
    cell.detailTextLabel.numberOfLines = 2;
    cell.imageView.image = DAISymbolImage(spec.iconName, spec.iconTint);
    if (spec.switchGetter && spec.switchSetter) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [DAITheme amberSwitchOn:spec.switchGetter() target:self action:@selector(hubSwitchChanged:)];
        sw.tag = indexPath.row;
        cell.accessoryView = sw;
    } else {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)hubSwitchChanged:(UISwitch *)sw {
    NSArray<DAIHubItemSpec *> *items = [self currentDisplayItems];
    if (sw.tag >= 0 && sw.tag < (NSInteger)items.count) {
        DAIHubItemSpec *spec = items[(NSUInteger)sw.tag];
        if (spec.switchSetter) spec.switchSetter(sw.on);
    }
    [self.tableView reloadData];
    [self refreshTabHeader];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [DAITheme styleCell:cell];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray<DAIHubItemSpec *> *items = [self currentDisplayItems];
    if (indexPath.row >= (NSInteger)items.count) return;
    DAIHubItemSpec *spec = items[(NSUInteger)indexPath.row];
    if (spec.tapAction) {
        [DAIDiagnosticLog recordEvent:[NSString stringWithFormat:@"打开功能：%@", spec.title]];
        spec.tapAction(self);
    }
}

@end

#pragma mark - 9. Clean Root Settings Controller (虎渐渐抖音助手)

@implementation DAISettingsController

+ (void)presentFromTopViewController {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return;
    if ([top isKindOfClass:[DAIHubRootViewController class]] ||
        [top isKindOfClass:[DAISettingsController class]] ||
        ([top isKindOfClass:[UINavigationController class]] &&
         ([((UINavigationController *)top).viewControllers.firstObject isKindOfClass:[DAIHubRootViewController class]] ||
          [((UINavigationController *)top).viewControllers.firstObject isKindOfClass:[DAISettingsController class]]))) {
        return;
    }
    DAIHubRootViewController *hub = [[DAIHubRootViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:hub];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [DAITheme applyLiquidGlassBackdropToNavigationController:nav];
    [top presentViewController:nav animated:YES completion:nil];
}

+ (void)presentHistoryFromTopViewController {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return;
    DAIHistoryViewController *vc = [[DAIHistoryViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭" style:UIBarButtonItemStyleDone target:vc action:@selector(dai_dismissModal)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [DAITheme applyLiquidGlassBackdropToNavigationController:nav];
    [top presentViewController:nav animated:YES completion:nil];
}

+ (void)presentModuleWithKey:(NSString *)moduleKey {
    UIViewController *top = [DAIVideoExtractor topMostViewController];
    if (!top) return;
    if (![DAIAuthorGate isUnlocked]) {
        [DAIAuthorGate presentLockAlertFromViewController:top];
        return;
    }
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
    [DAITheme applyLiquidGlassBackdropToNavigationController:nav];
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
    return [NSString stringWithFormat:@"留言反馈与版本更新通知请加入官方 TG 频道 %@。", kDAITelegramChannelURL];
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
                [card showPlainText:diag title:@"抖音 41.6.0 运行时探测"];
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
