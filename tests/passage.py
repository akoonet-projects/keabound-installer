"""Lance par passage.sh, contre l'interface en marche : passage.py ADRESSE MOT_DE_PASSE RESEAU reserver|verifier [MAC]"""
import http.client
import json
import sys

hote, mdp, reseau, action, *reste = sys.argv[1:]
cookies, jeton = {}, ''


def page(chemin, **corps):
    c = http.client.HTTPConnection(hote, 8053, timeout=90)
    c.request('POST' if corps else 'GET', '/api/' + chemin, json.dumps(corps) if corps else None,
              {'Content-Type': 'application/json', 'X-Jeton': jeton, 'Cookie': '; '.join(f'{k}={v}' for k, v in cookies.items())})
    r = c.getresponse()
    x = json.loads(r.read())
    for v in r.headers.get_all('Set-Cookie') or []:
        k, _, v = v.partition(';')[0].partition('=')
        cookies[k] = v
    assert r.status == 200, (chemin, r.status, x)
    return x


jeton = page('connexion', mot_de_passe=mdp)['jeton']
d = page('dhcp')
assert d['type'] == 'kea' and not d['erreur'], d
if action == 'reserver':
    page('dhcp/reservation', droits=d['droits'], neuf={'nom': reste[1], 'mac': reste[0], 'ip': f'{reseau}.{reste[2]}'})
else:
    x = page('agents')
    assert set(x['serveurs'].values()) == {'ok'} and x['dhcp'] == 'ok', x
    t = json.dumps(d)
    assert f'{reseau}.60' in t and 'imprimante' in t, t[:3000]
    assert all(s.get('ok') for s in page('tout')['serveurs']), 'Unbound illisible'
print(action, ': OK')
