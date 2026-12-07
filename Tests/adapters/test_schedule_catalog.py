import importlib.util
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

module = Path(__file__).resolve().parents[2]/"plugins/hermes/schedule_catalog.py"
spec=importlib.util.spec_from_file_location("schedule_catalog",module)
catalog=importlib.util.module_from_spec(spec)
spec.loader.exec_module(catalog)


class ScheduleCatalogTests(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup)
        self.home=Path(tmp.name).resolve()
        self.hermes=self.home/".hermes"; self.codex=self.home/".codex"; self.hermes.mkdir()
        self.env=patch.dict("os.environ",HERMES_HOME=str(self.hermes),CODEX_HOME=str(self.codex))
        self.env.start(); self.addCleanup(self.env.stop)

    def add_jobs(self, root):
        target=root/"cron/jobs.json"; target.parent.mkdir(parents=True)
        target.write_text(json.dumps({"jobs":[{"id":"private-native-id","name":"weekly check","enabled":True,
            "state":"scheduled","schedule_display":"every day","next_run_at":"2026-12-08T11:00:00+03:00",
            "last_run_at":None,"prompt":"DO_NOT_SHARE_PROMPT","script":"/DO_NOT_SHARE_PATH",
            "deliver":"DO_NOT_SHARE_DEST","origin":"DO_NOT_SHARE_CHAT","last_error":"DO_NOT_SHARE_ERROR"},
            {"id":"2","name":"DO_NOT_SHARE_…","prompt":"DO_NOT_SHARE_DERIVED","enabled":False,"schedule":{"expr":"* * * * *"}}
        ]}))
        return target

    def test_exact_profile_scope_and_private_fields(self):
        file=self.add_jobs(self.hermes); self.add_jobs(self.hermes/"profiles"/"other")
        before=file.read_bytes()
        payload=catalog.collect({"profiles":["default"]})
        self.assertEqual([g["profile"] for g in payload["groups"]],["","default"])
        jobs=payload["groups"][1]["rows"]
        self.assertEqual(jobs[0]["name"],"weekly check")
        self.assertEqual(jobs[0]["next"],1796716800)
        self.assertEqual(jobs[1]["name"],"")
        self.assertNotIn("DO_NOT_SHARE",json.dumps(payload))
        self.assertNotIn("private-native-id",json.dumps(payload))
        self.assertEqual(file.read_bytes(),before)
        with self.assertRaises(ValueError): catalog.collect({"profiles":["../other"]})
        (self.hermes/"profiles"/"sym").symlink_to(self.hermes)
        self.assertEqual(catalog.collect({"profiles":["sym"]})["groups"][1]["status"],"unavailable")

    def test_empty_is_not_malformed_or_missing(self):
        self.assertEqual(catalog.hermes(self.hermes,"default")["status"],"empty")
        self.assertEqual(catalog.hermes(self.home/"absent","p")["status"],"missing")
        f=self.add_jobs(self.hermes);f.write_text('{"jobs":false}')
        self.assertEqual(catalog.hermes(self.hermes,"default")["status"],"unavailable")

    def test_codex_database_excludes_prompts_handles_accounts_and_files(self):
        db=self.codex/"sqlite/codex.db";db.parent.mkdir(parents=True)
        con=sqlite3.connect(db)
        con.execute("create table automations(id,name,prompt,status,rrule,next_run_at,last_run_at,kind,user_id)")
        con.execute("insert into automations values('a','Morning','DO_NOT_SHARE','ACTIVE','FREQ=DAILY',1796716800000,null,'cron','one')")
        con.execute("insert into automations values('b','Not a cron','DO_NOT_SHARE','ACTIVE','',null,null,'heartbeat','one')")
        con.commit()
        before=db.read_bytes()
        g=catalog.codex(self.codex)
        self.assertEqual([(j["name"],j["next"]) for j in g["rows"]],[("Morning",1796716800)])
        self.assertNotIn("DO_NOT_SHARE",json.dumps(g));self.assertEqual(before,db.read_bytes())
        con.execute("insert into automations values('c','Different owner','','ACTIVE','',null,null,'cron','two')")
        con.commit();con.close()
        self.assertEqual(catalog.codex(self.codex)["status"],"multipleAccounts")
        self.assertEqual(catalog.codex(self.codex)["rows"],[])

    def test_toml_and_oversize(self):
        d=self.codex/'automations'/'example';d.mkdir(parents=True)
        (d/'automation.toml').write_text('id="example"\nname="Briefing"\nstatus="ACTIVE"\nrrule="FREQ=WEEKLY"\nprompt="DO_NOT_SHARE"\n')
        try: import tomllib
        except ImportError:
            self.assertEqual(catalog.codex(self.codex)["status"],"partialParser")
        else:
            self.assertEqual(catalog.codex(self.codex)["rows"][0]["name"],"Briefing")
            self.assertNotIn("DO_NOT_SHARE",json.dumps(catalog.codex(self.codex)))
        f=self.add_jobs(self.hermes); f.write_text('{"jobs":'+json.dumps([{"id":str(i)} for i in range(205)])+'}')
        g=catalog.hermes(self.hermes,"default")
        self.assertTrue(g["more"]);self.assertEqual(len(g["rows"]),200)
