import { useId, useState } from 'react'
import { ArrowRight, Package, Store, LogOut, ShieldCheck, MapPin } from 'lucide-react'
import { api, useMarket, useAction, useLoad, ErrorBox, Heading, formData, Loading } from './shared'

const phoneFormat = /^\+?(?:[0-9]{1,3}[ -]?)?(?:\([0-9]{2,5}\)[ -]?)?[0-9]+(?:[ -][0-9]+)*$/
const phoneHint = 'Введите от 10 до 15 цифр, например +7 (999) 123-45-67'

function PhoneField() {
  const id = useId()
  const [phone, setPhone] = useState('')
  const [error, setError] = useState('')
  function change(event) {
    const input = event.currentTarget
    const clean = input.value.replace(/[^0-9+() -]|(?!^)\+/g, '')
    const filtered = clean !== input.value
    const digits = clean.replace(/[^0-9]/g, '').length
    const invalid = clean && (!phoneFormat.test(clean.trim()) || digits < 10 || digits > 15)
    setPhone(clean)
    input.setCustomValidity(invalid ? phoneHint : '')
    setError(filtered ? 'В номере допустимы цифры, + в начале, пробелы, скобки и дефисы.' : '')
  }
  return (
    <label>
      Телефон для доставки (необязательно)
      <input
        type="tel"
        inputMode="tel"
        name="phone"
        maxLength={32}
        autoComplete="tel"
        placeholder="+7 (999) 123-45-67"
        value={phone}
        onChange={change}
        onInvalid={() => setError(phoneHint)}
        onBlur={(e) => setError(e.currentTarget.validationMessage)}
        aria-describedby={id}
      />
      <small id={id} className={error ? 'danger' : 'muted'} aria-live="polite">
        {error || 'От 10 до 15 цифр'}
      </small>
    </label>
  )
}

export function Auth({ after }) {
  const { login } = useMarket()
  const [register, setRegister] = useState(false)
  const { busy, error, run } = useAction()
  function submit(event) {
    event.preventDefault()
    const data = formData(event)
    run(async () => {
      const session = await api(register ? '/auth/register' : '/auth/login', 'POST', data)
      await login(session.access_token, after)
    })
  }
  return (
    <form className="stack auth" onSubmit={submit}>
      <h2>{register ? 'Создать аккаунт' : 'Вход на Полку'}</h2>
      {register && (
        <label>
          Имя и фамилия
          <input name="full_name" required maxLength={150} autoComplete="name" />
        </label>
      )}
      <label>
        Электронная почта
        <input name="email" type="email" required autoComplete="email" placeholder="name@example.com" />
      </label>
      {register && <PhoneField />}
      <label>
        Пароль
        <input
          name="password"
          type="password"
          minLength={8}
          maxLength={128}
          required
          placeholder="Не менее 8 символов"
          autoComplete={register ? 'new-password' : 'current-password'}
        />
      </label>
      <ErrorBox message={error} />
      <button className="primary" disabled={busy}>
        {register ? 'Зарегистрироваться' : 'Войти'}
      </button>
      <button className="textButton" type="button" onClick={() => setRegister(!register)}>
        {register ? 'Уже есть аккаунт? Войти' : 'Создать аккаунт'}
      </button>
    </form>
  )
}

export const addressText = (a) =>
  [a.city, a.street, 'д. ' + a.house, a.apartment && 'кв. ' + a.apartment].filter(Boolean).join(', ')

export function Account() {
  const { me, logout } = useMarket()
  const points = useLoad('/delivery-points')
  return (
    <>
      <Heading>Мой профиль</Heading>
      <div className="columns">
        <section className="panel stack">
          <h2>{me.full_name}</h2>
          <span>{me.email}</span>
          {me.phone && <span>{me.phone}</span>}
          <a className="linkrow" href="#/orders">
            <Package />
            Мои заказы
            <ArrowRight />
          </a>
          <a className="linkrow" href="#/seller">
            <Store />
            {me.seller_id ? 'Мой магазин' : 'Стать продавцом'}
            <ArrowRight />
          </a>
          {me.role === 'admin' && (
            <a className="linkrow" href="#/admin">
              <ShieldCheck />
              Управление заказами
              <ArrowRight />
            </a>
          )}
          <button className="ghost" onClick={logout}>
            <LogOut size={18} /> Выйти
          </button>
        </section>
        <section className="panel stack">
          <h2>Адреса доставки</h2>
          <p className="muted">Выберите один из этих адресов при оформлении заказа в корзине.</p>
          {!points.data ? (
            <Loading resource={points} />
          ) : (
            points.data.map((a) => (
              <div className="feature" key={a.id}>
                <MapPin size={18} />
                {addressText(a)}
              </div>
            ))
          )}
        </section>
      </div>
    </>
  )
}
