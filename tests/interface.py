"""Lance par lxc.sh : ce que l'interface demande au systeme, sur l'installation en marche."""
import http.client
import json
import socket
import ssl
import sys
import time

hote, mdp, reseau = sys.argv[1:]


class Page:
    def __init__(self, contexte=None):
        self.contexte, self.cookies, self.jeton = contexte, {}, ''
        self.jeton = self('connexion', mot_de_passe=mdp)['jeton']

    def __call__(self, chemin, post=False, **corps):
        if self.contexte:
            c = http.client.HTTPSConnection('dns.example.net', 443, context=self.contexte, timeout=90)
            c._create_connection = lambda *a, **k: socket.create_connection((hote, 443), 30)
        else:
            c = http.client.HTTPConnection(hote, 8053, timeout=90)
        post = post or bool(corps)
        c.request('POST' if post else 'GET', '/api/' + chemin, json.dumps(corps) if post else None,
                  {'Content-Type': 'application/json', 'X-Jeton': self.jeton, 'Cookie': '; '.join(f'{k}={v}' for k, v in self.cookies.items())})
        r = c.getresponse()
        x = json.loads(r.read())
        for v in r.headers.get_all('Set-Cookie') or []:
            k, _, v = v.partition(';')[0].partition('=')
            self.cookies[k] = v
        assert r.status == 200, (chemin, r.status, x)
        return x


p = Page()
print('Ping :', p('plan/ping', reseau=f'{reseau}.0/24'))
assert p('plan/ping', reseau=f'{reseau}.0/24')['vus'] >= 3        # la passerelle, ce serveur et le client
x = p('agents')
assert x['commande_maj'] == 'keabound update' and set(x['serveurs'].values()) == {'ok'} and x['dhcp'] == 'ok', x
x = p('paquets')
print('Mises a jour :', x)
assert x['serveurs']['keabound']['etat'] in ('ok', 'disponible') and x['dhcp']['etat'] in ('ok', 'disponible'), x
for action in ('relire', 'redemarrer'):
    print(action, ':', p(f'dhcp/service/{action}', post=True))
assert not p('dhcp')['erreur']
print('Reveil :', p('plan/reveiller', mac='02:00:00:00:00:01', reseau=f'{reseau}.0/24'))
p('acces/nom', nom='dns.example.net')
p('acces/importer', certificat=open('/tmp/cert.pem').read(), cle=open('/tmp/cle.pem').read())
time.sleep(1)
s = Page(ssl.create_default_context(cafile='/tmp/cert.pem'))
assert s('acces')['securise']
s('acces/redirection', oui=True)
print('Interface : tout est OK')
