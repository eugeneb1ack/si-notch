import importlib.util
import json
import os
import sys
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

    def test_hermes_only_identifiable_running_owner_overrides_schedule(self):
        f=self.add_jobs(self.hermes)
        f.write_text(json.dumps({"jobs":[{"id":i,"name":i,"state":st,"enabled":enabled} for i, st, enabled in
            [("live","scheduled",True),("claimed","scheduled",True),("reused","scheduled",True),
             ("gone","running",True),("done","completed",False),("bad","error",False),
             ("stopped","paused",False),("unverified","scheduled",True)]]}))
        db=f.with_name("executions.db")
        con=sqlite3.connect(db)
        con.execute("CREATE TABLE executions(job_id,status,pid,process_started_at,error)")
        con.executemany("INSERT INTO executions VALUES(?,?,?,?,?)",[
            ("live","running",100,77,"HIDDEN"),("live","failed",0,0,"HIDDEN"),
            ("claimed","claimed",100,77,""),("reused","running",100,999999,""),
            ("gone","running",101,77,""),("unverified","running",100,None,""),
            ("done","completed",100,77,"")])
        con.commit();con.close()
        before=db.read_bytes()
        with patch.object(catalog, "owner_start", side_effect={100:77,101:None}.get):
            rows={j["name"]:j["state"] for j in catalog.hermes(self.hermes,"default")["rows"]}
        self.assertEqual(rows,{"live":"running","claimed":"scheduled","reused":"scheduled","gone":"scheduled",
            "done":"completed","bad":"error","stopped":"paused","unverified":"scheduled"})
        self.assertEqual(db.read_bytes(),before)

    @unittest.skipUnless(sys.platform == "darwin" or sys.platform.startswith("linux"), "Unix fingerprint")
    def test_system_owner_fingerprint_is_stable_for_current_process(self):
        now = catalog.owner_start(os.getpid())
        self.assertIsNotNone(now);self.assertGreater(now,0)
        self.assertEqual(now,catalog.owner_start(os.getpid()))
        self.assertIsNone(catalog.owner_start(0))
        self.assertIsNone(catalog.owner_start(2**40))

    def test_missing_or_unusable_live_ledger_keeps_jobs(self):
        path=self.add_jobs(self.hermes)
        db=path.with_name("executions.db")
        self.assertEqual(catalog.hermes(self.hermes,"default")["rows"][0]["state"],"scheduled")
        self.assertFalse(db.exists())
        db.write_bytes(b"not sqlite")
        self.assertEqual(catalog.hermes(self.hermes,"default")["rows"][0]["state"],"scheduled")
        db.unlink();db.symlink_to(path)
        self.assertEqual(catalog.hermes(self.hermes,"default")["rows"][0]["state"],"scheduled")

    def test_codex_only_nonplaceholder_in_progress_accounts_for_live_turn(self):
        db=self.codex/"sqlite/codex.db";db.parent.mkdir(parents=True)
        con=sqlite3.connect(db)
        con.execute("create table automations(id,name,rrule,status,kind)")
        con.execute("create table automation_runs(thread_id,automation_id,status,inbox_summary)")
        for ident,thread,status in (("running","thread","IN_PROGRESS"),("reserved","pending:foo","IN_PROGRESS"),
                                    ("review","other","PENDING_REVIEW"),("done","last","ARCHIVED")):
            con.execute("insert into automations values(?,?, 'daily','ACTIVE','cron')",(ident,ident))
            con.execute("insert into automation_runs values(?,?,?,'DO_NOT_SHARE')",(thread,ident,status))
        con.commit();con.close()
        group=catalog.codex(self.codex);self.assertNotIn("DO_NOT_SHARE",json.dumps(group))
        self.assertEqual({j["name"]:j["state"] for j in group["rows"]},
                         {"running":"running","reserved":"active","review":"active","done":"active"})
