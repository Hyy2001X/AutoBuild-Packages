'use strict';
'require view';
'require poll';
'require fs';
'require rpc';
'require ui';

var COLLECT_SCRIPT = '/usr/share/onliner/onliner.sh';
var POLL_INTERVAL = 5;

var callHostHints = rpc.declare({
	object: 'luci-rpc',
	method: 'getHostHints',
	expect: { '': {} }
});

function normalizeMac(mac) {
	return String(mac || '').toUpperCase();
}

function compareIPv4(a, b) {
	var left = a.split('.').map(Number);
	var right = b.split('.').map(Number);

	for (var i = 0; i < 4; i++)
		if (left[i] !== right[i])
			return left[i] - right[i];

	return 0;
}

/*
 * Parse the tab separated output of onliner.sh:
 *
 *   <mac> <TAB> <interface> <TAB> <address> <TAB> <hostname>
 *
 * The same MAC may occur several times (one line per IPv4/IPv6 address).
 * Hostnames from luci-rpc host hints are used as a fallback for static
 * leases which do not appear in /tmp/dhcp.leases.
 */
function parseHosts(result, hints) {
	var hostMap = {};
	var hintMap = {};
	var stdout = (result && typeof result.stdout === 'string') ? result.stdout : '';

	Object.keys(hints || {}).forEach(function(mac) {
		hintMap[normalizeMac(mac)] = hints[mac];
	});

	stdout.split(/\r?\n/).forEach(function(line) {
		if (line === '')
			return;

		var fields = line.split('\t');

		if (fields.length < 3)
			return;

		var mac = normalizeMac(fields[0]);

		if (!/^[0-9A-F]{2}(:[0-9A-F]{2}){5}$/.test(mac))
			return;

		var device = (fields[1] || '').trim();
		var address = (fields[2] || '').trim();
		var hostname = (fields[3] || '').trim();

		if (hostname === '*')
			hostname = '';

		if (address === '')
			return;

		var host = hostMap[mac];

		if (!host) {
			host = hostMap[mac] = {
				mac: mac,
				name: hostname,
				devices: [],
				ipv4: [],
				ipv6: []
			};
		}

		if (!host.name && hostname)
			host.name = hostname;

		if (device && host.devices.indexOf(device) < 0)
			host.devices.push(device);

		if (address.indexOf(':') >= 0) {
			if (host.ipv6.indexOf(address) < 0)
				host.ipv6.push(address);
		}
		else if (host.ipv4.indexOf(address) < 0) {
			host.ipv4.push(address);
		}
	});

	var hosts = [];

	Object.keys(hostMap).forEach(function(mac) {
		var host = hostMap[mac];
		var hint = hintMap[mac];

		if (!host.name && hint && hint.name && hint.name !== '*')
			host.name = hint.name;

		host.ipv4.sort(compareIPv4);
		host.ipv6.sort();
		hosts.push(host);
	});

	hosts.sort(function(a, b) {
		var left = (a.name || '').toLowerCase();
		var right = (b.name || '').toLowerCase();

		if (left !== right)
			return left < right ? -1 : 1;

		return a.mac < b.mac ? -1 : (a.mac > b.mac ? 1 : 0);
	});

	return hosts;
}

function addressContent(addresses) {
	if (addresses.length === 0)
		return '-';

	return E('div', {}, addresses.map(function(address) {
		return E('div', { 'style': 'word-break: break-all' }, address);
	}));
}

function rowForHost(host) {
	return [
		host.name || '-',
		addressContent(host.ipv4),
		addressContent(host.ipv6),
		host.mac,
		host.devices.join(', ') || '-'
	];
}

return view.extend({
	load: function() {
		return Promise.all([
			fs.exec('/bin/sh', [ COLLECT_SCRIPT ]).catch(function(err) {
				return {
					code: -1,
					stdout: '',
					stderr: err && err.message ? err.message : String(err)
				};
			}),
			L.resolveDefault(callHostHints(), {})
		]);
	},

	update: function(table, summary, hosts, error) {
		var rows = error ? [] : hosts.map(rowForHost);

		cbi_update_table(table, rows,
			E('em', {}, error || _('当前无用户在线')));

		if (error) {
			summary.textContent = _('数据获取失败，每 5 秒自动重试。');
		}
		else {
			summary.textContent = _('共 %d 台在线设备，最后更新：%s。')
				.format(hosts.length, new Date().toLocaleTimeString());
		}
	},

	render: function(data) {
		var result = data[0] || {};
		var hints = data[1] || {};
		var error = null;

		if (result.code !== 0) {
			error = ((typeof result.stderr === 'string') ? result.stderr.trim() : '') ||
				_('无法执行在线用户采集脚本');
		}

		var hosts = error ? [] : parseHosts(result, hints);

		var summary = E('div', { 'class': 'cbi-map-descr' },
			_('正在收集数据…'));

		var table = E('table', { 'id': 'onliner-table', 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th col-3' }, _('主机名')),
				E('th', { 'class': 'th col-2' }, _('IPv4 地址')),
				E('th', { 'class': 'th col-3 hide-xs' }, _('IPv6 地址')),
				E('th', { 'class': 'th col-2' }, _('MAC 地址')),
				E('th', { 'class': 'th col-2 hide-xs' }, _('接口'))
			]),
			E('tr', { 'class': 'tr placeholder' }, [
				E('td', { 'class': 'td', 'colspan': 5 },
					E('em', {}, _('正在收集数据…')))
			])
		]);

		var container = E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('在线用户')),
			E('div', { 'class': 'cbi-map-descr' },
				_('通过 ARP/NDP 邻居表统计当前在线设备。由于邻居缓存存在老化时间，设备离线后可能需要一段时间才会从列表中消失。')),
			E('div', { 'class': 'cbi-section' }, [
				summary,
				E('div', { 'class': 'cbi-section-node' }, table)
			])
		]);

		this.update(table, summary, hosts, error);

		poll.add(L.bind(function() {
			return fs.exec('/bin/sh', [ COLLECT_SCRIPT ]).then(L.bind(function(result) {
				if (!result || result.code !== 0) {
					var message = (result && typeof result.stderr === 'string' &&
						result.stderr.trim()) || _('无法执行在线用户采集脚本');

					throw new Error(message);
				}

				this.update(table, summary, parseHosts(result, hints), null);
			}, this)).catch(L.bind(function(err) {
				this.update(table, summary, [],
					err && err.message ? err.message : String(err));
			}, this));
		}, this), POLL_INTERVAL);

		return container;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
