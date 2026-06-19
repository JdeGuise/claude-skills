// Entry point: starts the web UI + the background worker in one process.
//
//   npm start            -> web UI + worker
//   npm run once         -> run the worker once and exit (handy for testing)
import { getConfig } from "./config.js";
import { startServer } from "./server.js";
// import { startWorker, runOnce } from "./worker.js";  // <- your domain logic

const once = process.argv.includes("--once");

if (once) {
  getConfig();
  // runOnce(getConfig())
  //   .then(() => process.exit(0))
  //   .catch((e) => { console.error(e.message); process.exit(1); });
  console.log("(--once mode: wire up runOnce in worker.js)");
} else {
  getConfig(); // load/seed config.json
  // startWorker();  // arm cron / background loop
  const port = Number(process.env.PORT) || __APP_PORT__;
  const host = process.env.HOST || "127.0.0.1";
  startServer(port, host);
  console.log("Running. Edit settings in the web UI. Ctrl+C to stop.");
}
