from pathlib import Path
import unittest
import yaml
ROOT=Path(__file__).resolve().parents[1]

class ConfigurationTests(unittest.TestCase):
    def test_manifest_wiring_and_baseline(self):
        docs={p.stem:yaml.safe_load(p.read_text()) for p in (ROOT/'phase2/openshift').glob('*.yaml')}
        dep=docs['deployment']['spec']; pod=dep['template']['spec'];container=pod['containers'][0]
        self.assertEqual(dep['selector']['matchLabels'],docs['service']['spec']['selector'])
        self.assertEqual(docs['service']['spec']['ports'][0]['targetPort'],container['ports'][0]['name'])
        self.assertFalse(pod['automountServiceAccountToken'])
        self.assertTrue(container['securityContext']['readOnlyRootFilesystem'])
        self.assertFalse(container['securityContext']['allowPrivilegeEscalation'])
        self.assertEqual(container['volumeMounts'][0]['mountPath'],'/tmp')

    def test_router_networkpolicy_matches_rosa_ovn_label(self):
        policy=yaml.safe_load((ROOT/'phase2/openshift/networkpolicy.yaml').read_text())
        selector=policy['spec']['ingress'][0]['from'][0]['namespaceSelector']['matchLabels']
        self.assertEqual(selector,{'policy-group.network.openshift.io/ingress':''})
        self.assertEqual(policy['spec']['ingress'][0]['ports'][0]['port'],8080)

    def test_cluster_build_outputs_to_imagestream(self):
        bc=yaml.safe_load((ROOT/'phase2/openshift/buildconfig.yaml').read_text())['spec']
        stream=yaml.safe_load((ROOT/'phase2/openshift/imagestream.yaml').read_text())
        self.assertEqual(bc['source']['type'],'Binary')
        self.assertEqual(bc['strategy']['dockerStrategy']['dockerfilePath'],'Containerfile')
        self.assertTrue((ROOT/'phase2/app/Containerfile').exists())
        self.assertEqual(bc['output']['to']['name'],stream['metadata']['name']+':latest')

    def test_gitlab_cr_uses_openshift_routes(self):
        cr=yaml.safe_load((ROOT/'phase2/openshift/gitlab/gitlab.yaml').read_text())
        values=cr['spec']['chart']['values']
        self.assertEqual(cr['apiVersion'],'apps.gitlab.com/v1beta1')
        self.assertFalse(values['nginx-ingress']['enabled'])
        ingress=values['global']['ingress']
        self.assertEqual(ingress['class'],'none')
        self.assertFalse(ingress['configureCertmanager'])
        self.assertEqual(ingress['annotations']['route.openshift.io/termination'],'edge')
        self.assertTrue(values['global']['hosts']['https'])
        self.assertFalse(values['gitlab']['gitlab-shell']['enabled'])

    def test_runner_template_wiring(self):
        text=(ROOT/'phase2/openshift/gitlab/runner.yaml').read_text().replace('__CA_LINE__','# none')
        cm,runner=list(yaml.safe_load_all(text))
        self.assertEqual(runner['spec']['config'],cm['metadata']['name'])
        self.assertIn('service_account = "__JOB_SERVICE_ACCOUNT__"',cm['data']['config.toml'])
        self.assertEqual(runner['spec']['token'],'__RUNNER_NAME__-token')

    def test_in_cluster_runner_rbac_has_no_secret_or_broad_access(self):
        docs=list(yaml.safe_load_all((ROOT/'gitlab/in-cluster-runner-rbac.yaml').read_text()))
        role=[d for d in docs if d['kind']=='Role'][0]
        for rule in role['rules']:
            self.assertNotIn('secrets',rule['resources'])
            self.assertNotIn('*',rule['verbs'])
            if 'create' in rule['verbs']:
                self.assertEqual(rule['resources'],['buildconfigs/instantiatebinary'])
                self.assertEqual(rule['resourceNames'],['webhook-dashboard'])
        bindings={d['roleRef']['name'] for d in docs if d['kind']=='RoleBinding'}
        self.assertEqual(bindings,{'gitlab-app-builder','gitlab-app-deployer','system:image-puller'})

    def test_pipeline_deploys_built_digest_on_protected_runner(self):
        pipeline=yaml.safe_load((ROOT/'phase2/.gitlab-ci.yml').read_text())
        self.assertEqual(pipeline['.rosa']['tags'],['rosa-deploy'])
        self.assertIn('build',pipeline['deploy']['needs'])
        self.assertTrue(any('IMAGE_REF' in c for c in pipeline['deploy']['script']))
        self.assertEqual(pipeline['deploy']['when'],'manual')

    def test_deployer_cannot_create_or_read_secrets(self):
        role=list(yaml.safe_load_all((ROOT/'gitlab/deployer-rbac.yaml').read_text()))[1]
        for rule in role['rules']:
            self.assertNotIn('secrets',rule['resources'])
            self.assertNotIn('create',rule['verbs'])
            self.assertNotIn('*',rule['verbs'])
            self.assertTrue(rule['resourceNames'])

    def test_gitlab_jobs_use_scalar_commands(self):
        pipeline=yaml.safe_load((ROOT/'phase2/.gitlab-ci.yml').read_text())
        for name,job in pipeline.items():
            if not isinstance(job,dict):continue
            for phase in ['script','before_script','after_script']:
                for command in job.get(phase,[]):self.assertIsInstance(command,str,(name,command))
        self.assertEqual(yaml.safe_load((ROOT/'.gitlab-ci.yml').read_text())['include'][0]['local'],'phase2/.gitlab-ci.yml')
