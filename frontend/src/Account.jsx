import { useState } from 'react'
import { ArrowRight, Package, Store, LogOut, ShieldCheck, MapPin } from 'lucide-react'
import { api, useMarket, useAction, useLoad, ErrorBox, Heading, formData, Loading } from './shared'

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
      {register && (
        <label>
          Телефон для доставки
          <input
            type="tel"
            name="phone"
            maxLength={32}
            autoComplete="tel"
            placeholder="+7 999 123-45-67"
          />
        </label>
      )}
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

export function AddressFields() {
  return (
    <div className="fields">
      <label>
        Город
        <input name="city" required maxLength={150} autoComplete="address-level2" />
      </label>
      <label>
        Улица
        <input name="street" required maxLength={150} />
      </label>
      <label>
        Дом
        <input name="house" required maxLength={150} />
      </label>
      <label>
        Квартира
        <input name="apartment" maxLength={30} />
      </label>
    </div>
  )
}
export const addressText = (a) =>
  [a.city, a.street, 'д. ' + a.house, a.apartment && 'кв. ' + a.apartment].filter(Boolean).join(', ')

export function Account() {
  const { me, logout } = useMarket()
  const addresses = useLoad('/addresses')
  const [adding, setAdding] = useState(false)
  const { error, busy, run } = useAction()
  function save(event) {
    event.preventDefault()
    const data = formData(event)
    run(async () => {
      await api('/addresses', 'POST', data)
      addresses.refresh()
      setAdding(false)
    })
  }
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
          {!addresses.data ? (
            <Loading resource={addresses} />
          ) : (
            addresses.data.map((a) => (
              <div className="feature" key={a.id}>
                <MapPin size={18} />
                {addressText(a)}
              </div>
            ))
          )}
          {adding ? (
            <form className="stack" onSubmit={save}>
              <AddressFields />
              <ErrorBox message={error} />
              <button className="primary" disabled={busy}>
                Сохранить адрес
              </button>
            </form>
          ) : (
            <button className="soft" onClick={() => setAdding(true)}>
              Добавить адрес
            </button>
          )}
        </section>
      </div>
    </>
  )
}
