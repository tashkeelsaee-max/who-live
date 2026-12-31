import { existsSync } from 'node:fs';
import { createApp } from './app.js';

if (existsSync('.env')) process.loadEnvFile('.env');
// Render tells the service its own address
process.env.PUBLIC_URL ||= process.env.RENDER_EXTERNAL_URL ?? '';
const port = Number(process.env.PORT ?? 3000);
createApp(process.env).listen(port, () => console.log(`Who Live server: http://localhost:${port}`));
