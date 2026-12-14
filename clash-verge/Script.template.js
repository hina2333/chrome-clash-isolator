// ============================================================================
// Chrome Clash Isolator - Clash Verge (Mihomo) Global Extend Script Template
// 兼容任意机场订阅（换机场后自动识别全部新节点，无需修改 Chrome 或启动器）
// ============================================================================
// 使用说明：
// 1. 下方 BEGIN/END 标记之间的 CHROME_PROFILES 由启动器自动同步维护，
//    也可手工修改单个配置的 mode：
//    - "global" : 100% 所有网页流量强制走该配置专属节点（无视任何分流规则，最安全）
//    - "rule"   : 中国大陆直连 + 一切海外流量 100% 锁死该配置专属节点（无视机场杂项分流组）
// 2. 各策略组默认首位为 REJECT（断网保护 / Fail-Closed）：
//    首次启用或换新机场后，在你手动为每个配置挑好独立节点前绝不会默认串 IP 或直连。
// 3. 如需接入独立购买的独享住宅/静态 SOCKS5/HTTP 节点，可直接写入下方 EXTRA_PROXIES。
// ============================================================================

// >>> BEGIN CHROME_PROFILES_AUTO
const CHROME_PROFILES = [
];
// <<< END CHROME_PROFILES_AUTO

// 可选：独立于机场之外的专属静态节点（支持 socks5 / http / vless / ss 等标准 Mihomo 格式）
// 示例：
// const EXTRA_PROXIES = [
//   { name: "🏠 Residential-US-01", type: "socks5", server: "1.2.3.4", port: 1080, username: "user", password: "pass", udp: true }
// ];
const EXTRA_PROXIES = [];

// 过滤机场订阅中的非真实节点（剩余流量、到期提醒、官网公告等提示项）
const INFO_NODE_PATTERN = /剩余|流量|套餐|到期|过期|重置|官网|网址|公告|通知|群组|频道|客服|邀请|返利|订阅|更新|失联|距离|下次|说明|地址|expire|traffic|reset/i;

function main(config, profileName) {
  if (!config || typeof config !== "object") {
    return config;
  }

  config.proxies = Array.isArray(config.proxies) ? config.proxies : [];
  config["proxy-groups"] = Array.isArray(config["proxy-groups"]) ? config["proxy-groups"] : [];

  // 1. 注入可选的独立静态节点（去重）
  var existingProxyNames = {};
  for (var i = 0; i < config.proxies.length; i++) {
    if (config.proxies[i] && config.proxies[i].name) {
      existingProxyNames[config.proxies[i].name] = true;
    }
  }
  var extraNames = [];
  for (var j = 0; j < EXTRA_PROXIES.length; j++) {
    var ep = EXTRA_PROXIES[j];
    if (ep && ep.name) {
      extraNames.push(ep.name);
      if (!existingProxyNames[ep.name]) {
        config.proxies.push(ep);
        existingProxyNames[ep.name] = true;
      }
    }
  }

  // 未纳管任何 Chrome 配置时直接返回原配置，不影响正常使用
  if (!Array.isArray(CHROME_PROFILES) || CHROME_PROFILES.length === 0) {
    return config;
  }

  // 2. 收集当前订阅中的全部可用真实节点名
  var validProxyNames = [];
  for (var k = 0; k < extraNames.length; k++) {
    validProxyNames.push(extraNames[k]);
  }
  for (var m = 0; m < config.proxies.length; m++) {
    var proxy = config.proxies[m];
    if (!proxy || !proxy.name) continue;
    if (extraNames.indexOf(proxy.name) !== -1) continue;
    if (INFO_NODE_PATTERN.test(proxy.name)) continue;
    validProxyNames.push(proxy.name);
  }

  // 兼容使用 proxy-providers 的机场订阅
  var providerNames = [];
  if (config["proxy-providers"] && typeof config["proxy-providers"] === "object") {
    var keys = Object.keys(config["proxy-providers"]);
    for (var p = 0; p < keys.length; p++) {
      providerNames.push(keys[p]);
    }
  }

  // 3. 构建全部受控 Chrome 专属策略组与本地监听端口
  var managedGroupNames = {};
  var managedListenerNames = {};
  var managedPorts = {};
  var chromeGroups = [];
  var chromeListeners = [];
  var needSubRules = false;
  var newSubRules = {};

  for (var idx = 0; idx < CHROME_PROFILES.length; idx++) {
    var item = CHROME_PROFILES[idx];
    if (!item || !item.id || !item.group || !item.port) continue;

    var listenerName = "chrome-" + item.id;
    managedGroupNames[item.group] = true;
    managedListenerNames[listenerName] = true;
    managedPorts[item.port] = true;

    var groupProxies = ["REJECT"].concat(validProxyNames);
    var groupObj = {
      name: item.group,
      type: "select",
      proxies: groupProxies
    };
    if (providerNames.length > 0) {
      groupObj.use = providerNames.slice();
    }
    chromeGroups.push(groupObj);

    var listenerObj = {
      name: listenerName,
      type: "mixed",
      port: item.port,
      listen: "127.0.0.1",
      udp: true
    };

    if (item.mode === "rule") {
      var subRuleName = "sub-" + listenerName;
      needSubRules = true;
      newSubRules[subRuleName] = [
        "GEOIP,LAN,DIRECT,no-resolve",
        "GEOSITE,cn,DIRECT",
        "GEOIP,CN,DIRECT",
        "MATCH," + item.group
      ];
      listenerObj.rule = subRuleName;
    } else {
      listenerObj.proxy = item.group;
    }

    chromeListeners.push(listenerObj);
  }

  // 4. 幂等合并 proxy-groups（Chrome 策略组置顶方便管理）
  var filteredGroups = [];
  for (var g = 0; g < config["proxy-groups"].length; g++) {
    var grp = config["proxy-groups"][g];
    if (grp && grp.name && managedGroupNames[grp.name]) continue;
    filteredGroups.push(grp);
  }
  config["proxy-groups"] = chromeGroups.concat(filteredGroups);

  // 5. 幂等合并 listeners
  var existingListeners = Array.isArray(config.listeners) ? config.listeners : [];
  var filteredListeners = [];
  for (var l = 0; l < existingListeners.length; l++) {
    var lst = existingListeners[l];
    if (!lst) continue;
    if (managedListenerNames[lst.name] || managedPorts[lst.port]) continue;
    filteredListeners.push(lst);
  }
  config.listeners = filteredListeners.concat(chromeListeners);

  // 6. 如存在 rule 模式配置，幂等合并 sub-rules
  if (needSubRules) {
    config["sub-rules"] = (config["sub-rules"] && typeof config["sub-rules"] === "object")
      ? config["sub-rules"]
      : {};
    var srKeys = Object.keys(newSubRules);
    for (var s = 0; s < srKeys.length; s++) {
      config["sub-rules"][srKeys[s]] = newSubRules[srKeys[s]];
    }
  }

  return config;
}
