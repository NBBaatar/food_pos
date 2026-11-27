import { closePool, one, query } from '../src/db/pool';
import { writeAudit } from '../src/lib/audit';
import { hashPassword } from '../src/lib/password';

/**
 * Хэрэглэгчийг ADMIN (супер) эрхтэй болгох CLI.
 *
 *   npm run db:make-admin -- admin@foodpos.mn
 *   npm run db:make-admin -- admin@foodpos.mn --password=ShineNuuC@123
 *   npm run db:make-admin            # хэрэглэгчдийн жагсаалт
 *
 * Байгаа бүртгэлийн роль, төлөв, нэвтрэх эрхийг нээж, түгжээг гаргана.
 * --password өгвөл нууц үгийг сольж, хуучин сессүүдийг хаана.
 */

interface UserRow {
  id: string;
  employeeNo: string;
  firstName: string;
  lastName: string;
  email: string;
  role: string;
  status: string;
  canLogin: boolean;
}

function parseArgs(argv: string[]): { email?: string; password?: string } {
  let email: string | undefined;
  let password: string | undefined;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i]!;
    if (arg === '--password' || arg === '-p') {
      password = argv[i + 1];
      i += 1;
    } else if (arg.startsWith('--password=')) {
      password = arg.slice('--password='.length);
    } else if (!arg.startsWith('-') && email === undefined) {
      email = arg.trim();
    }
  }

  return { email, password };
}

async function listUsers(): Promise<void> {
  const users = await query<UserRow>(
    `SELECT id, employee_no AS "employeeNo", first_name AS "firstName", last_name AS "lastName",
            email, role, status, can_login AS "canLogin"
       FROM users
      WHERE deleted_at IS NULL
      ORDER BY role, email
      LIMIT 50`,
  );

  if (users.length === 0) {
    console.log('Хэрэглэгч байхгүй. Эхлээд `npm run db:setup` ба `npm run db:seed` ажиллуулна уу.');
    return;
  }

  console.log('Одоогийн хэрэглэгчид (дээд тал нь 50):\n');
  console.log('  РОЛЬ     И-МЭЙЛ                        НЭР                 НЭВТРЭХ');
  for (const user of users) {
    console.log(
      `  ${user.role.padEnd(8)} ${user.email.padEnd(29)} ${`${user.lastName} ${user.firstName}`.padEnd(19)} ${
        user.canLogin && user.status === 'ACTIVE' ? 'тийм' : 'үгүй'
      }`,
    );
  }
  console.log('\nАдмин болгох: npm run db:make-admin -- <и-мэйл> [--password=<нууц үг>]');
}

async function main(): Promise<void> {
  const { email, password } = parseArgs(process.argv.slice(2));

  if (!email) {
    await listUsers();
    return;
  }

  if (password !== undefined && password.length < 8) {
    console.error('Нууц үг дор хаяж 8 тэмдэгт байх ёстой.');
    process.exitCode = 1;
    return;
  }

  const passwordHash = password === undefined ? null : await hashPassword(password);

  const existing = await one<UserRow>(
    `SELECT id, employee_no AS "employeeNo", first_name AS "firstName", last_name AS "lastName",
            email, role, status, can_login AS "canLogin"
       FROM users
      WHERE lower(email) = lower($1)`,
    [email],
  );

  if (!existing) {
    console.error(`«${email}» и-мэйлтэй хэрэглэгч олдсонгүй.`);
    console.error('Жагсаалт харах: npm run db:make-admin');
    console.error('Эхлээд `npm run db:seed` ажиллуулж demo хэрэглэгчдээ бүртгэнэ үү.');
    process.exitCode = 1;
    return;
  }

  if (passwordHash === null) {
    await one(
      `UPDATE users
          SET role = 'ADMIN', status = 'ACTIVE', can_login = true, deleted_at = NULL,
              failed_login_attempts = 0, locked_until = NULL, must_change_password = false,
              updated_at = now()
        WHERE id = $1::uuid
        RETURNING id`,
      [existing.id],
    );
  } else {
    await one(
      `UPDATE users
          SET role = 'ADMIN', status = 'ACTIVE', can_login = true, deleted_at = NULL,
              failed_login_attempts = 0, locked_until = NULL, must_change_password = false,
              password_hash = $2, one_time_password_hash = NULL, one_time_password_expires_at = NULL,
              updated_at = now()
        WHERE id = $1::uuid
        RETURNING id`,
      [existing.id, passwordHash],
    );
  }

  // Нууц үг сольсон бол хуучин сессүүдийг хүчингүй болгоно
  if (passwordHash !== null) {
    await one('DELETE FROM refresh_tokens WHERE user_id = $1::uuid RETURNING id', [existing.id]);
  }

  await writeAudit({
    actorId: null,
    action: 'user.role_change',
    entity: 'user',
    entityId: existing.id,
    before: { role: existing.role, status: existing.status, canLogin: existing.canLogin },
    after: { role: 'ADMIN', status: 'ACTIVE', canLogin: true, source: 'cli' },
  });

  console.log('✓ ADMIN эрх олгогдлоо');
  console.log(`  ${existing.lastName} ${existing.firstName} — ${existing.email}`);
  if (passwordHash !== null) {
    console.log(`  Нууц үг шинэчлэгдэж, хуучин сессүүд хаагдлаа.`);
  } else {
    console.log('  Нууц үг хэвээр — одоогийн нууц үгээрээ нэвтэрнэ үү.');
  }
}

main()
  .catch((error) => {
    console.error('Алдаа:', error);
    process.exitCode = 1;
  })
  .finally(async () => {
    await closePool();
  });
